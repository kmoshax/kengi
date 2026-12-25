//! Does what the engine asks, for as long as it is there. The engine starts another program when this one crashes or its code
//! changes, and that one goes on with the same world.
const std = @import("std");
const bridge = @import("bridge");
const core = @import("core");
const At = @import("things.zig").At;
const between = @import("blend.zig").between;
const drawing = @import("drawing.zig");
const Drift = @import("drift.zig").Drift;
const Input = @import("input").Input;
const keys = @import("keys.zig");
const marks = @import("marks.zig");
const messages = @import("messages.zig");
const saving = @import("saving.zig");
const walls = @import("walls.zig");
const work = @import("work.zig");
const worlds = @import("world.zig");
const World = worlds.World;
const Entity = worlds.Entity;
const linux = std.os.linux;
const things = worlds.things;

/// How many ticks back the server can look.
const history_ticks = 24;
const Past = struct { tick: u32, world: *World };

/// One tick ago.
var before: *World = undefined;
/// The last ticks, to look at the world as somebody with a slow connection saw it.
var history: [history_ticks]Past = undefined;
/// On the computer of a player, others are drawn between these two worlds from the server.
var from_server: struct { before: *World, after: *World, is_known: bool = false } = undefined;
/// Where our own player still seems to be, after the server has corrected us.
var drift: Drift = undefined;
/// Between two ticks, only for a picture.
var shown: *World = undefined;

pub fn main(arguments: core.List(core.Text)) void {
    const shared = open(arguments) orelse return core.complain(.fixed("the engine starts a game: engine/kengi play <its folder>"));
    ignoreCtrlC();
    work.shared = shared;
    makeWorlds();

    // What a tick makes is gone after it.
    var memory: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    core.memory.* = memory.allocator();
    begin();
    obey(shared, &memory);
}

fn open(arguments: core.List(core.Text)) ?*bridge.Shared {
    if (arguments.items.len != 1) return null;
    const file = std.fmt.parseInt(i32, arguments.items[0].slice(), 10) catch return null;
    return bridge.open(file) catch null;
}

/// It reaches every program in the terminal, but the engine decides when we end.
fn ignoreCtrlC() void {
    std.posix.sigaction(.INT, &.{ .handler = .{ .handler = std.posix.SIG.IGN }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
}

fn obey(shared: *bridge.Shared, memory: *std.heap.ArenaAllocator) void {
    const engine = linux.getppid();
    var done = @atomicLoad(u32, &shared.asked, .acquire);
    // Tells the engine that we are ready. A command that made the previous program crash is skipped.
    @atomicStore(u32, &shared.answered, done, .release);
    @atomicStore(u32, &shared.ready, shared.ready +% 1, .release);
    bridge.wake(&shared.ready);

    while (true) {
        bridge.wait(&shared.asked, done, 500);
        const asked = @atomicLoad(u32, &shared.asked, .acquire);
        if (asked == done) {
            const engine_is_gone = linux.getppid() != engine;
            if (engine_is_gone) return;
            continue;
        }
        run(shared.command);
        core.flush();
        _ = memory.reset(.retain_capacity);
        done = asked;
        @atomicStore(u32, &shared.answered, done, .release);
        bridge.wake(&shared.answered);
    }
}

fn makeWorlds() void {
    work.now = newWorld();
    before = newWorld();
    shown = newWorld();
    from_server = .{ .before = newWorld(), .after = newWorld() };
    drift = .{ .shown = newWorld(), .right = newWorld(), .waiting = newWorld() };
    for (&history) |*past| past.* = .{ .tick = 0, .world = newWorld() };
}

fn newWorld() *World {
    const world = std.heap.page_allocator.create(World) catch @panic("there is no memory left");
    world.clear();
    return world;
}

fn begin() void {
    work.current = .{ .own = work.now, .others = work.now };
    const goes_on = saving.takeOver();
    saving.describe();
    if (!goes_on) return run(.start);

    before.* = work.now.*;
    walls.begin(false);
}

fn run(command: bridge.Command) void {
    work.current = .{ .own = work.now, .others = work.now, .clock = work.shared.clock };
    switch (command) {
        .start => start(),
        .tick => tick(),
        .predict => predict(),
        .view => view(),
        .join => join(),
        .leave => leave(),
        .load => {
            drift.begin(work.now, work.shared.me, work.shared.clock_ahead);
            saving.receive(work.now);
        },
        .correct => drift.end(work.now, work.shared.me, work.shared.clock_ahead),
        .show => {
            std.mem.swap(*World, &from_server.before, &from_server.after);
            saving.receive(from_server.after);
            from_server.is_known = true;
        },
    }
    switch (command) {
        .start, .tick, .load, .join, .leave => saving.keep(),
        .predict, .correct, .view, .show => {},
    }
}

fn start() void {
    work.now.clear();
    before.clear();
    for (&history) |*past| past.tick = 0;
    from_server.is_known = false;
    work.shared.dropped = 0;
    walls.begin(true);
    marks.begin();
}

fn join() void {
    const slot = work.shared.me;
    inline for (things) |Known| if (Known.is_played and slot < Known.max) {
        if (!Known.can_begin) @compileError("somebody may join at any time, so every field of " ++ Known.word ++ " needs a value to begin with");
        const at = work.now.pool(Known).put(slot, Known.begin());
        act(at, Known.table.on_join, .{});
    };
    messages.deliver();
}

fn leave() void {
    const slot = work.shared.me;
    inline for (things) |Known| if (Known.is_played and slot < Known.max) {
        work.now.pool(Known).places[slot].is_taken = false;
    };
}

/// Whoever appears during this tick has its first update in the next one.
fn tick() void {
    remember();
    for (Entity.all().items) |thing| {
        if (!thing.at.isThere()) continue;
        const input = inputOf(thing.at);
        const next: work.Work = .{
            .who = thing.at,
            .own = work.now,
            .others = if (input.seen == 0) work.now else worldAt(input.seen),
            .clock = work.shared.clock,
        };
        work.do(next, thing.table.on_update, .{ keys.given(input), work.shared.dt });
    }
    messages.deliver();
}

fn act(who: At, handler: anytype, given: anytype) void {
    work.do(.{ .who = who, .own = work.now, .others = work.now, .clock = work.shared.clock }, handler, given);
}

fn inputOf(at: At) Input {
    return if (worlds.is_played[at.thing]) work.shared.inputs[at.slot] else .{};
}

/// The world as it is now is the result of the tick before this one.
fn remember() void {
    const last_tick = work.shared.tick -% 1;
    before.* = work.now.*;
    const past = &history[last_tick % history_ticks];
    past.tick = last_tick;
    past.world.* = work.now.*;
}

/// The world after tick `wanted`. A slower connection than we remember gets the oldest world that we have.
fn worldAt(wanted: u32) *World {
    const newest = work.shared.tick -% 1;
    var number = std.math.clamp(wanted, newest -| (history_ticks - 1), newest);
    while (number < newest) : (number += 1) {
        const past = history[number % history_ticks];
        if (past.tick == number) return past.world;
    }
    return work.now;
}

/// Plays our own part ahead of the server. Nobody else changes.
fn predict() void {
    const shared = work.shared;
    inline for (things) |Known| if (Known.is_played and shared.me < Known.max) {
        const place = &work.now.pool(Known).places[shared.me];
        before.pool(Known).places[shared.me] = place.*;
        if (!place.isThere()) return;

        const next: work.Work = .{
            .who = work.now.pool(Known).at(shared.me),
            .own = work.now,
            .others = work.now,
            .clock = shared.clock_ahead,
            .is_guess = true,
        };
        work.do(next, Known.table.on_update, .{ keys.given(shared.inputs[shared.me]), shared.dt });
    };
}

fn view() void {
    drawing.begin();
    inline for (things) |Known| {
        for (&shown.pool(Known).places, 0..) |*place, slot| place.* = shownNow(Known, slot);
    }
    work.current = .{ .own = shown, .others = shown, .is_guess = true, .is_drawing = true };

    for (Entity.all().items) |thing| {
        var next = work.current;
        next.who = thing.at;
        next.clock = if (work.isLocal(thing.at)) work.shared.clock_ahead else work.shared.clock;
        work.do(next, thing.table.on_view, .{});
    }
}

/// Our own part is ahead of the server. Everything else is where the server last said.
fn shownNow(comptime Known: type, slot: usize) worlds.Pool(Known).Place {
    const shared = work.shared;
    const is_own = Known.is_played and slot == shared.me;
    const is_told = from_server.is_known and !is_own;
    const earlier = &(if (is_told) from_server.before else before).pool(Known).places[slot];
    const later = &(if (is_told) from_server.after else work.now).pool(Known).places[slot];
    if (!later.isThere()) return .{};

    var place = later.*;
    const was_there = earlier.isThere() and earlier.life == later.life;
    if (was_there) place.data = if (is_told)
        between(earlier.data, later.data, shared.blend_others, shared.clock)
    else
        between(earlier.data, later.data, shared.blend, shared.clock_ahead);
    if (is_own) drift.move(Known, &place, slot, shared.clock_ahead);
    return place;
}
