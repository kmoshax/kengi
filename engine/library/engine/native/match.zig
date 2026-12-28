//! Does what the engine asks, for as long as it is there. The engine starts another program when this one crashes or its code
//! changes, and that one goes on with the same world.
const std = @import("std");
const bridge = @import("bridge");
const core = @import("core");
const around = @import("around.zig");
const At = @import("things.zig").At;
const between = @import("blend.zig").between;
const Between = @import("blend.zig").Between;
const drawing = @import("drawing.zig");
const Drift = @import("drift.zig").Drift;
const Ears = @import("heard.zig").Ears;
const Input = @import("input").Input;
const keys = @import("keys.zig");
const materials = @import("materials.zig");
const messages = @import("messages.zig");
const memories = @import("memories.zig");
const samples = @import("samples.zig");
const saving = @import("saving.zig");
const shapes = @import("shapes.zig");
const walls = @import("walls.zig");
const written = @import("written.zig");
const work = @import("work.zig");
const worlds = @import("world.zig");
const World = worlds.World;
const Entity = worlds.Entity;
const every = bridge.rows.every;
const linux = std.os.linux;
const things = worlds.things;

/// How many ticks back the server can look.
const history_ticks = 24;
const Past = struct { tick: u32, world: *World };

/// The last ticks, to look at the world as somebody with a slow connection saw it. A player has those at which they did something.
var history: [history_ticks]Past = undefined;
/// Where our own player still seems to be, after the server has corrected us.
var drift: Drift = undefined;
/// Between two ticks, only for a picture.
var shown: *World = undefined;

pub fn main(arguments: core.List(core.Text)) void {
    const shared = open(arguments) orelse return core.complain(.fixed("the engine starts a game: engine/kengi play <its folder>"));
    ignoreCtrlC();
    work.shared = shared;
    materials.begin();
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
    work.before = newWorld();
    shown = newWorld();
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
    work.shared.seats = worlds.seats;
    const goes_on = saving.takeOver();
    saving.describe();
    if (!goes_on) return run(.start);

    work.before.* = work.now.*;
    walls.begin(false);
    shapes.begin();
    memories.recall();
}

fn run(command: bridge.Command) void {
    samples.begin();
    around.begin();
    work.current = .{ .own = work.now, .others = work.now, .clock = work.shared.clock };
    switch (command) {
        .start => start(),
        .tick => tick(),
        .predict => predict(),
        .view => view(),
        .join => join(),
        .leave => leave(),
        .load => load(),
        .correct => drift.end(work.now, work.shared.me, work.shared.clock_ahead),
    }
    switch (command) {
        .start, .tick, .join, .leave => {
            saving.keep();
            memories.keep();
        },
        .load => memories.keep(),
        .predict, .correct, .view => {},
    }
}

fn start() void {
    work.now.clear();
    work.before.clear();
    for (&history) |*past| past.tick = 0;
    work.shared.dropped = 0;
    walls.begin(true);
    shapes.begin();

    inline for (things) |Known| if (Known.table.on_start) |_| {
        if (!Known.can_begin) @compileError("nobody says what a " ++ Known.word ++ " begins with, so every field of it needs a value");
        for (0..Known.max) |slot| {
            const at = work.now.pool(Known).put(slot, Known.begin());
            around.came(at);
            act(at, Known.table.on_start, .{});
        }
    };
    messages.deliver();
}

fn join() void {
    const slot = work.shared.me;
    work.before.* = work.now.*;
    inline for (things) |Known| if (Known.is_played and slot < Known.max) {
        if (!Known.can_begin) @compileError("somebody may join at any time, so every field of " ++ Known.word ++ " needs a value to begin with");
        const at = work.now.pool(Known).put(slot, Known.begin());
        around.came(at);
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
    walls.step(work.shared.dt);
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
    work.before.* = work.now.*;
    const past = &history[last_tick % history_ticks];
    past.tick = last_tick;
    past.world.* = work.now.*;
    if (last_tick % every == 0) rememberAsSeen(last_tick);
}

/// Players are not told of the ticks just before this one, and see everybody on the way there. What they do then has to meet the others
/// where it looked as if they were.
fn rememberAsSeen(told_tick: u32) void {
    const earlier = history[(told_tick -% every) % history_ticks];
    const later = history[told_tick % history_ticks];
    if (earlier.tick +% every != told_tick) return;

    for (1..every) |step| {
        const tick_between = earlier.tick + @as(u32, @intCast(step));
        const world = history[tick_between % history_ticks].world;
        inline for (things) |Known| {
            for (&world.pool(Known).places, &earlier.world.pool(Known).places, &later.world.pool(Known).places) |*place, *was, *is| {
                place.* = placeSeen(Known, was, is, earlier.tick, later.tick, @floatFromInt(tick_between));
            }
        }
    }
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

/// The server has said how our own player was after a tick. It says nothing else about everybody at once: what is known of the others,
/// and how old that is, stands in `Knowledge`.
fn load() void {
    const shared = work.shared;
    drift.begin(work.now, shared.me, shared.clock_ahead);
    inline for (things) |Known| if (Known.is_played and shared.me < Known.max) {
        work.now.pool(Known).places[shared.me] = saving.told(Known, shared.me, shared.tick);
        saving.keepOne(Known, shared.me);
    };
}

/// The world that our own player saw at that tick, which is what the server lets them bump into.
fn worldSeenAt(wanted: u32) *World {
    const past = &history[wanted % history_ticks];
    if (past.tick == wanted) return past.world;

    inline for (things) |Known| {
        for (&past.world.pool(Known).places, 0..) |*place, slot| place.* = seenAt(Known, slot, @floatFromInt(wanted));
    }
    past.tick = wanted;
    return past.world;
}

/// Somebody else at some moment, on the way from one tick that is known to the next.
fn seenAt(comptime Known: type, slot: usize, time: f64) Place(Known) {
    if (!saving.understandsServer()) return .{};
    const known = work.shared.knowledge.around(saving.rowOf(Known, slot), time);
    if (known.before == 0) return .{};
    const earlier = saving.told(Known, slot, known.before);
    if (known.after == 0) return earlier;

    const later = saving.told(Known, slot, known.after);
    return placeSeen(Known, &earlier, &later, known.before, known.after, time);
}

/// On both computers the same, to the last digit.
fn placeSeen(comptime Known: type, earlier: *const Place(Known), later: *const Place(Known), from: u32, to: u32, time: f64) Place(Known) {
    const ticks: f64 = @floatFromInt(to - from);
    const part = (time - @as(f64, @floatFromInt(from))) / ticks;
    const dt = work.shared.dt;
    return placeBetween(Known, earlier, later, .{ .part = part, .clock = time * dt, .seconds = ticks * dt });
}

/// Plays our own part ahead of the server. Nobody else changes.
fn predict() void {
    const shared = work.shared;
    inline for (things) |Known| if (Known.is_played and shared.me < Known.max) {
        const place = &work.now.pool(Known).places[shared.me];
        work.before.pool(Known).places[shared.me] = place.*;
        if (!place.isThere()) return;

        const input = shared.inputs[shared.me];
        const next: work.Work = .{
            .who = work.now.pool(Known).at(shared.me),
            .own = work.now,
            .others = if (input.seen == 0) work.now else worldSeenAt(input.seen),
            .clock = shared.clock_ahead,
            .is_guess = true,
        };
        work.do(next, Known.table.on_update, .{ keys.given(input), shared.dt });
        if (place.isThere()) place.data = written.asSent(place.data);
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
        next.clock = if (work.isOwn(thing.at)) work.shared.clock_ahead else work.shared.clock;
        work.do(next, thing.table.on_view, .{});
    }
    walls.show();
}

/// Our own part is ahead of the server. Everything else is seen a little later than it was.
fn shownNow(comptime Known: type, slot: usize) Place(Known) {
    const shared = work.shared;
    const is_own = Known.is_played and slot == shared.me;
    if (!is_own) return seenAt(Known, slot, shared.showing);

    const earlier = &work.before.pool(Known).places[slot];
    const later = &work.now.pool(Known).places[slot];
    var place = placeBetween(Known, earlier, later, .{ .part = shared.blend, .clock = shared.clock_ahead, .seconds = shared.dt });
    if (!place.isThere()) return place;

    drift.move(Known, &place, slot, shared.clock_ahead);
    earsOf(Known).hear(&place.data, shared.clock_ahead);
    return place;
}

fn earsOf(comptime Known: type) *Ears(Known) {
    const kept = struct {
        var ears: Ears(Known) = .{};
    };
    return &kept.ears;
}

/// Whoever comes or goes on the way does so at its end.
fn placeBetween(comptime Known: type, earlier: *const Place(Known), later: *const Place(Known), moment: Between) Place(Known) {
    const is_same = earlier.isThere() and later.isThere() and earlier.life == later.life;
    if (!is_same) return if (moment.part < 1) earlier.* else later.*;

    var place = later.*;
    place.data = between(earlier.data, later.data, moment);
    return place;
}

fn Place(comptime Known: type) type {
    return worlds.Pool(Known).Place;
}
