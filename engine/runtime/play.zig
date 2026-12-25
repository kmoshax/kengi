//! Runs a compiled game: calls each entity, delivers events, and draws what is between two ticks. It is compiled into the
//! game program, together with the `game.zig` that was made from the game.
const std = @import("std");
const kit = @import("kit");
const bridge = @import("bridge");
const worlds = @import("world.zig");
pub const Context = @import("context.zig").Context;
const Layout = @import("layout.zig").Layout;
const Snapshot = @import("snapshot.zig").Snapshot;
const between = @import("blend.zig").between;
const Shared = bridge.Shared;

/// How many ticks back the server can look.
const history_ticks = 24;

/// Whether a person or a bot steers this kind of entity.
fn controlled(comptime T: type) bool {
    return @hasDecl(T, "controlled") and T.controlled;
}

pub fn Game(comptime game: type) type {
    return struct {
        const World = worlds.World(game);
        const Ctx = Context(game);
        const Fields = Layout(game);
        const Message = Snapshot(game);
        comptime {
            if (World.size > @sizeOf(@FieldType(Shared, "world"))) @compileError("the world is too big");
            if (Message.size > bridge.max_message) @compileError("the networked world is too big for one message");
        }

        /// The world without its events.
        const Copy = struct {
            bytes: [World.size]u8 align(64) = @splat(0),

            fn world(self: *Copy) *World {
                return @ptrCast(@alignCast(&self.bytes));
            }

            fn keep(self: *Copy, from: *World) void {
                self.world().state().* = from.state().*;
            }
        };
        const Past = struct { tick: u32 = 0, copy: Copy = .{} };

        /// One tick ago.
        var before: Copy = .{};
        /// The last ticks, so the server can look at the world as a player with a slow connection saw it.
        var history: [history_ticks]Past = @splat(.{});
        /// On a player's computer, others are drawn between these two worlds from the server.
        var others: struct { from: Copy = .{}, to: Copy = .{}, known: bool = false } = .{};

        fn worldOf(shared: *Shared) *World {
            return @ptrCast(@alignCast(&shared.world));
        }

        /// Called once when the game program starts, also after a code change.
        pub fn attach(shared: *Shared) void {
            readKinds(shared);
            readButtons(shared);
            kit.walls.solids = .{ .list = shared.solids[0..shared.solid_count], .planes = shared.planes[0..shared.plane_count] };
            kit.walls.boxes = .{ .list = boxesOf(shared) };

            const has_world = shared.field_count != 0 and (Fields.same(shared) or Fields.adopt(shared));
            if (!has_world) start(shared);
            // Events of a tick that crashed halfway must not arrive a second time.
            worldOf(shared).events.count = 0;

            shared.state_start = World.start;
            shared.state_size = World.size - World.start;
            Fields.write(shared);
            before.keep(worldOf(shared));
            writeLevel(shared);
        }

        pub fn run(shared: *Shared) void {
            switch (shared.command) {
                .start => start(shared),
                .tick => {
                    remember(shared);
                    tick(shared);
                },
                .predict => predict(shared),
                .view => view(shared),
                .save => Message.save(shared, worldOf(shared)),
                .load => Message.load(shared, worldOf(shared)),
                .show => {
                    others.known = true;
                    others.from.keep(others.to.world());
                    Message.load(shared, others.to.world());
                },
                .join => join(shared),
                .leave => leave(shared),
            }
        }

        fn start(shared: *Shared) void {
            @memset(shared.world[0..World.size], 0);
            before = .{};
            for (&history) |*past| past.tick = 0;
            others.known = false;
            shared.dropped = 0;
            buildBlocks(shared);
            writeLevel(shared);
        }

        fn readButtons(shared: *Shared) void {
            shared.button_count = game.buttons.len;
            @memcpy(shared.buttons[0..game.buttons.len], &game.buttons);
        }

        fn readKinds(shared: *Shared) void {
            if (!@hasDecl(game, "blocks")) return;
            shared.kinds[0] = .{ .color = @splat(0), .glow = 0, .surface = .plaster };
            for (game.blocks.kinds, shared.kinds[1..][0..game.blocks.kinds.len]) |kind, *to| to.* = kind;

            const has_world = shared.field_count != 0;
            const has_other_size = !std.mem.eql(u32, &shared.grid, &game.blocks.size);
            if (has_world and has_other_size) buildBlocks(shared);
            kit.walls.cells = shared.blocks();
        }

        /// Makes the world of blocks, with a few threads.
        fn buildBlocks(shared: *Shared) void {
            if (!@hasDecl(game, "blocks")) return;
            shared.grid = game.blocks.size;
            kit.walls.cells = shared.blocks();
            const cells = shared.ledger.start(kit.walls.cells.total());

            const thread_count = 4;
            var threads: [thread_count]?std.Thread = @splat(null);
            for (&threads, 0..) |*thread, part| {
                thread.* = std.Thread.spawn(.{}, buildRows, .{ shared.grid, cells, part, thread_count }) catch null;
                if (thread.* == null) buildRows(shared.grid, cells, part, thread_count);
            }
            for (threads) |thread| if (thread) |running| running.join();

            shared.ledger.finish();
        }

        fn buildRows(grid: [3]u32, cells: []u8, first: usize, every: usize) void {
            const wide, const high, const deep = grid;
            var z = first;
            while (z < deep) : (z += every) for (0..wide) |x| {
                kit.blocks.column = cells[high * (x + wide * z) ..][0..high];
                game.blocks.column(fromMiddle(x, wide), fromMiddle(z, deep));
            };
        }

        fn fromMiddle(cell: usize, size: u32) f32 {
            return @as(f32, @floatFromInt(cell)) - @as(f32, @floatFromInt(size / 2)) + 0.5;
        }

        /// A map file takes the place of the game's own scene.
        fn boxesOf(shared: *const Shared) []const kit.Block {
            const has_map = shared.solid_count > 0;
            return if (has_map) &.{} else game.level;
        }

        fn writeLevel(shared: *Shared) void {
            shared.box_count = 0;
            for (boxesOf(shared)) |box| shared.box(box.center, box.size, 0, 0, box.color);
            shared.level_count = shared.box_count;
        }

        fn join(shared: *Shared) void {
            const world = worldOf(shared);
            inline for (game.entities) |T| if (controlled(T) and shared.me < T.capacity) {
                const pool = world.pool(T);
                pool.place(shared.me, .{});
                var context: Ctx = .{ .world = world, .seen = world, .shared = shared, .slot = @intCast(shared.me) };
                if (@hasDecl(T, "join")) pool.items[shared.me].join(&context);
            };
        }

        fn leave(shared: *Shared) void {
            inline for (game.entities) |T| {
                if (controlled(T) and shared.me < T.capacity) worldOf(shared).pool(T).remove(shared.me);
            }
        }

        fn tick(shared: *Shared) void {
            inline for (game.entities) |T| {
                // Entities that appear during this tick start on the next one.
                const alive = worldOf(shared).pool(T).alive;
                for (alive, 0..) |is_alive, slot| if (is_alive) update(shared, T, slot, false);
            }
            deliver(shared);
        }

        /// Runs our own player ahead of the server. Nobody else changes.
        fn predict(shared: *Shared) void {
            inline for (game.entities) |T| if (controlled(T) and shared.me < T.capacity) {
                const pool = worldOf(shared).pool(T);
                const old = before.world().pool(T);
                old.items[shared.me] = pool.items[shared.me];
                old.alive[shared.me] = pool.alive[shared.me];
                old.version[shared.me] = pool.version[shared.me];
                if (pool.alive[shared.me]) update(shared, T, shared.me, true);
            };
        }

        fn update(shared: *Shared, comptime T: type, slot: usize, quiet: bool) void {
            if (!@hasDecl(T, "update")) return;
            const world = worldOf(shared);
            const pool = world.pool(T);
            var context: Ctx = .{ .world = world, .seen = world, .shared = shared, .slot = @intCast(slot), .quiet = quiet };

            if (comptime controlled(T)) {
                context.me = slot == shared.me;
                context.input = shared.inputs[slot];
                if (!quiet and context.input.seen != 0) context.seen = worldAt(shared, context.input.seen);
            }
            pool.items[slot].update(&context, shared.dt);
            if (context.removed and !quiet) pool.remove(slot);
        }

        /// The world as it is now is the result of the tick before this one.
        fn remember(shared: *Shared) void {
            const world = worldOf(shared);
            const last_tick = shared.tick -% 1;
            before.keep(world);
            history[last_tick % history_ticks].tick = last_tick;
            history[last_tick % history_ticks].copy.keep(world);
        }

        /// The world after tick `wanted`. A slower connection than we remember gets the oldest world we have.
        fn worldAt(shared: *Shared, wanted: u32) *World {
            const newest = shared.tick -% 1;
            var number = std.math.clamp(wanted, newest -| (history_ticks - 1), newest);
            while (number < newest) : (number += 1) {
                const past = &history[number % history_ticks];
                if (past.tick == number) return past.copy.world();
            }
            return worldOf(shared);
        }

        /// Those who receive events may send more. They are delivered too, until none is left or there is no room.
        fn deliver(shared: *Shared) void {
            const events = &worldOf(shared).events;
            var next: usize = 0;
            while (next < events.count) : (next += 1) {
                const event = events.items[next];
                inline for (game.entities, 0..) |T, entity_number| if (event.to_kind == entity_number) {
                    inline for (game.events, 0..) |Sent, event_number| {
                        if (event.kind == event_number) handle(shared, T, Sent, event);
                    }
                };
            }
            shared.dropped += events.lost;
            events.count = 0;
            events.lost = 0;
        }

        fn handle(shared: *Shared, comptime T: type, comptime Sent: type, event: worlds.Event) void {
            const handler = "on_" ++ comptime worlds.shortName(Sent);
            if (!@hasDecl(T, handler)) return;

            const world = worldOf(shared);
            const pool = world.pool(T);
            const receiver = pool.get(.{ .slot = event.slot, .version = event.version }) orelse return;
            const value = std.mem.bytesToValue(Sent, event.data[0..@sizeOf(Sent)]);

            var context: Ctx = .{ .world = world, .seen = world, .shared = shared, .slot = event.slot };
            @field(T, handler)(receiver, &context, value);
            if (context.removed) pool.remove(event.slot);
        }

        fn view(shared: *Shared) void {
            shared.box_count = shared.level_count;
            shared.body_count = 0;
            shared.panel_count = 0;
            shared.sky = .{ 0, 9, 1 };
            shared.ground = .{ 0.62, 0.54, 0.43 };

            inline for (game.entities, 0..) |T, entity_number| if (@hasDecl(T, "view")) {
                for (0..T.capacity) |slot| {
                    const me = controlled(T) and slot == shared.me;
                    const shown = shownNow(shared, T, slot, me) orelse continue;
                    var context: Ctx = .{
                        .world = worldOf(shared),
                        .seen = worldOf(shared),
                        .shared = shared,
                        .slot = @intCast(slot),
                        .quiet = true,
                        .me = me,
                        .key = @intCast(entity_number << 16 | slot),
                    };
                    shown.view(&context);
                }
            };
        }

        /// Our own player is ahead of the server. Everything else is where the server last said.
        fn shownNow(shared: *Shared, comptime T: type, slot: usize, me: bool) ?T {
            const from_server = others.known and !me;
            const now = (if (from_server) others.to.world() else worldOf(shared)).pool(T);
            const then = (if (from_server) others.from.world() else before.world()).pool(T);
            const part = if (from_server) shared.blend_others else shared.blend;

            if (!now.alive[slot]) return null;
            const was_there = then.alive[slot] and then.version[slot] == now.version[slot];
            return if (was_there) between(T, &then.items[slot], &now.items[slot], part) else now.items[slot];
        }
    };
}
