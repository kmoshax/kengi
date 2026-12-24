//! Runs compiled game code: calls each entity, delivers events, and draws what is between two ticks. It is compiled
//! into the game program, together with the generated `game.zig`.
const std = @import("std");
const kit = @import("kit");
const memory = @import("bridge");
const math = @import("math");
const physics = @import("physics");
const worlds = @import("world.zig");
const Layout = @import("layout.zig").Layout;
const Snapshot = @import("snapshot.zig").Snapshot;
const Shared = memory.Shared;
const World = worlds.World;
const Event = worlds.Event;
const indexOf = worlds.indexOf;
const listed = worlds.listed;

/// What a single entity function may use.
pub fn Context(comptime g: type) type {
    return struct {
        const Self = @This();
        world: *World(g),
        shared: *Shared,
        slot: u16,
        me: bool = false,
        input: kit.Input = .{},
        /// Different for every entity.
        key: u32 = 0,
        /// Predicting on a player's own computer: nobody else may be changed.
        quiet: bool = false,
        removed: bool = false,
        /// What the player saw when pressing the keys. Reading others looks here, so a shot that was on target
        /// on the player's screen is on target on the server too.
        seen: *World(g),

        pub fn id(c: *const Self, comptime T: type) kit.Id(T) {
            return c.world.pool(T).idOf(c.slot);
        }
        pub fn read(c: *const Self, comptime T: type, which: kit.Id(T)) ?*const T {
            return c.seen.pool(T).get(which);
        }
        pub fn all(c: *const Self, comptime T: type) Iterator(T) {
            return .{ .pool = c.seen.pool(T) };
        }
        pub fn send(c: *Self, comptime T: type, to: kit.Id(T), event: anytype) void {
            if (c.quiet) return;
            const E = @TypeOf(event);
            comptime std.debug.assert(@sizeOf(E) <= worlds.event_bytes);
            const queue = &c.world.events;
            if (queue.count == worlds.max_events) {
                queue.lost += 1;
                return;
            }
            var e: Event = .{
                .data = @splat(0),
                .kind = indexOf(g.events, E),
                .to_kind = indexOf(g.entities, T),
                .slot = to.slot,
                .version = to.version,
            };
            @memcpy(e.data[0..@sizeOf(E)], std.mem.asBytes(&event));
            queue.push(e);
        }
        pub fn spawn(c: *Self, value: anytype) void {
            if (c.quiet) return;
            if (c.world.pool(@TypeOf(value)).spawn(value) == null) c.shared.dropped += 1;
        }
        pub fn remove(c: *Self) void {
            c.removed = true;
        }
        /// The places that the map marks, going round.
        pub fn place(c: *const Self, n: f32) math.V3 {
            const which: usize = @intFromFloat(@max(0, n));
            const places = c.shared.places[0..c.shared.place_count];
            if (places.len > 0) return places[which % places.len].position;
            if (g.places.len == 0) return .{ 0, 2, 0 };
            return g.places[which % g.places.len];
        }
        pub fn camera(c: *Self, position: math.V3, yaw: f32, pitch: f32) void {
            c.shared.camera = .{ .position = position, .yaw = yaw, .pitch = pitch };
        }
        /// How many characters were loaded. With none, the game draws something simpler.
        pub fn characters(c: *const Self) f32 {
            return @floatFromInt(c.shared.model_count);
        }
        pub fn character(
            c: *Self,
            model: f32,
            feet: math.V3,
            yaw: f32,
            pitch: f32,
            velocity: math.V3,
            grounded: bool,
            bent: f32,
            lying: f32,
        ) void {
            const s = c.shared;
            if (s.model_count == 0 or s.body_count == memory.max_bodies) return;
            s.bodies[s.body_count] = .{
                .feet = feet,
                .yaw = yaw,
                .velocity = velocity,
                .pitch = pitch,
                .key = c.key,
                .model = @as(u32, @intFromFloat(@max(0, model))) % s.model_count,
                .grounded = grounded,
                .bent = math.clamp(bent, 0, 1),
                .lying = math.clamp(lying, 0, 1),
            };
            s.body_count += 1;
        }
        /// Gives the character drawn last something long to hold.
        pub fn characterHolds(c: *Self, bar: math.V3, right_hand: f32, left_hand: f32) void {
            const s = c.shared;
            if (s.body_count == 0) return;
            const body = &s.bodies[s.body_count - 1];
            body.holds_bar = true;
            body.bar = bar;
            body.right_hand = right_hand;
            body.left_hand = left_hand;
        }
        pub fn putBlock(c: *Self, position: math.V3, kind: anytype) void {
            // Our own computer only guesses where we walk. Blocks change when the server says so.
            if (c.quiet) return;
            const at = physics.cells.place(position);
            if (physics.cells.holds(at[0], at[1], at[2])) c.shared.setCell(physics.cells.index(at[0], at[1], at[2]), @backingInt(kind));
        }
        pub fn clock(c: *const Self) f32 {
            return c.shared.clock + c.shared.clock_from;
        }
        pub fn sky(c: *Self, yaw: f32, height: f32, dust: f32) void {
            c.shared.sky = .{ yaw, height, math.clamp(dust, 0, 1) };
        }
        pub fn panel(c: *Self, center: math.V2, size: math.V2, color: math.V3) void {
            const s = c.shared;
            if (s.panel_count == memory.max_panels) return;
            s.panels[s.panel_count] = .{ .center = center, .size = size, .color = color };
            s.panel_count += 1;
        }
        pub fn box(c: *Self, center: math.V3, size: math.V3, yaw: f32, color: math.V3) void {
            c.shared.box(center, size, yaw, 0, color);
        }
        pub fn boxAimed(c: *Self, center: math.V3, size: math.V3, yaw: f32, pitch: f32, color: math.V3) void {
            c.shared.box(center, size, yaw, pitch, color);
        }
    };
}

/// Whether a person or a bot steers this kind of entity.
fn controlled(comptime T: type) bool {
    return @hasDecl(T, "controlled") and T.controlled;
}

fn Iterator(comptime T: type) type {
    return struct {
        pool: *kit.Pool(T, T.capacity),
        at: usize = 0,
        pub fn next(self: *@This()) ?struct { id: kit.Id(T), it: *const T } {
            while (self.at < T.capacity) {
                const i = self.at;
                self.at += 1;
                if (self.pool.alive[i]) return .{ .id = self.pool.idOf(i), .it = &self.pool.items[i] };
            }
            return null;
        }
    };
}

pub fn Game(comptime g: type) type {
    return struct {
        const W = World(g);
        const Ctx = Context(g);
        const Fields = Layout(g);
        const Message = Snapshot(g);
        comptime {
            if (W.size > @sizeOf(@FieldType(Shared, "world"))) @compileError("the world is too big");
            if (Message.size > memory.max_message) @compileError("the networked world is too big for one message");
        }

        /// The world without its event queue.
        const State = [W.size - W.start]u8;
        fn stateOf(w: *W) *State {
            const bytes: [*]align(64) u8 = @ptrCast(@alignCast(w));
            return bytes[W.start..W.size];
        }
        const Copy = struct {
            bytes: [W.size]u8 align(64) = @splat(0),
            fn world(self: *@This()) *W {
                return @ptrCast(@alignCast(&self.bytes));
            }
            fn keep(self: *@This(), w: *W) void {
                stateOf(self.world()).* = stateOf(w).*;
            }
        };
        /// One tick ago.
        var before: Copy = .{};
        /// On a player's computer, others are drawn between these two worlds from the server.
        var others: [2]Copy = .{ .{}, .{} };
        var from_server = false;
        /// The last ticks, so the server can look at the world as a player with a slow connection saw it.
        const history_ticks = 24;
        var history: [history_ticks]Copy = @splat(.{});
        var history_tick: [history_ticks]u32 = @splat(0);

        fn worldOf(s: *Shared) *W {
            return @ptrCast(@alignCast(&s.world));
        }

        /// Called once when the game program starts, also after a code change.
        pub fn attach(s: *Shared) void {
            readKinds(s);
            readButtons(s);
            physics.map = .{ .solids = s.solids[0..s.solid_count], .planes = s.planes[0..s.plane_count] };
            if (s.field_count == 0 or !(Fields.same(s) or Fields.adopt(s))) start(s);
            // Events of a tick that crashed halfway must not arrive a second time.
            worldOf(s).events.count = 0;
            s.state_start = W.start;
            s.state_size = W.size - W.start;
            Fields.write(s);
            before.keep(worldOf(s));
            writeLevel(s);
        }

        pub fn run(s: *Shared) void {
            switch (s.command) {
                .start => start(s),
                .tick => {
                    before.keep(worldOf(s));
                    // The world as it is now is the result of the tick before this one.
                    const place = (s.tick -% 1) % history_ticks;
                    history[place].keep(worldOf(s));
                    history_tick[place] = s.tick -% 1;
                    tick(s);
                },
                .predict => predict(s),
                .view => view(s),
                .save => Message.save(s, worldOf(s)),
                .load => Message.load(s, worldOf(s)),
                .show => {
                    from_server = true;
                    others[0].keep(others[1].world());
                    Message.load(s, others[1].world());
                },
                .join => join(s),
                .leave => leave(s),
            }
        }

        fn start(s: *Shared) void {
            @memset(s.world[0..W.size], 0);
            before = .{};
            history_tick = @splat(0);
            from_server = false;
            s.dropped = 0;
            build(s);
            writeLevel(s);
        }
        fn readButtons(s: *Shared) void {
            s.button_count = g.buttons.len;
            @memcpy(s.buttons[0..g.buttons.len], &g.buttons);
        }
        fn readKinds(s: *Shared) void {
            if (!@hasDecl(g, "blocks")) return;
            s.kinds[0] = .{ .color = @splat(0), .glow = 0, .surface = .plaster };
            for (g.blocks.kinds, s.kinds[1..][0..g.blocks.kinds.len]) |k, *to| to.* = k;
            if (s.field_count != 0 and !std.mem.eql(u32, &s.grid, &g.blocks.size)) build(s);
            physics.cells = s.blocks();
        }
        /// Makes the world of blocks, with a few threads.
        fn build(s: *Shared) void {
            if (!@hasDecl(g, "blocks")) return;
            s.grid = g.blocks.size;
            physics.cells = s.blocks();
            @memset(s.cells[0..physics.cells.total()], 0);
            var threads: [4]?std.Thread = @splat(null);
            for (&threads, 0..) |*t, i| t.* = std.Thread.spawn(.{}, buildPart, .{ s, i, threads.len }) catch blk: {
                buildPart(s, i, threads.len);
                break :blk null;
            };
            for (threads) |t| if (t) |x| x.join();
            s.change_count = 0;
            s.grid_hash = std.hash.Wyhash.hash(0, s.cells[0..physics.cells.total()]);
            s.grid_version += 1;
        }
        fn buildPart(s: *Shared, first: usize, every: usize) void {
            const high = s.grid[1];
            var z = first;
            while (z < s.grid[2]) : (z += every) for (0..s.grid[0]) |x| {
                kit.blocks.column = s.cells[high * (x + s.grid[0] * z) ..][0..high];
                g.blocks.column(@as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(s.grid[0] / 2)) + 0.5, @as(f32, @floatFromInt(z)) - @as(f32, @floatFromInt(s.grid[2] / 2)) + 0.5);
            };
        }
        fn writeLevel(s: *Shared) void {
            s.box_count = 0;
            if (s.solid_count == 0) for (g.level) |b| s.box(b.center, b.size, 0, 0, b.color);
            s.level_count = s.box_count;
        }

        fn join(s: *Shared) void {
            const w = worldOf(s);
            inline for (g.entities) |T| if (controlled(T) and s.me < T.capacity) {
                const pool = w.pool(T);
                pool.place(s.me, .{});
                var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = @intCast(s.me) };
                if (@hasDecl(T, "join")) pool.items[s.me].join(&c);
            };
        }
        fn leave(s: *Shared) void {
            inline for (g.entities) |T| if (controlled(T) and s.me < T.capacity) worldOf(s).pool(T).remove(s.me);
        }

        fn update(s: *Shared, comptime T: type, slot: usize, quiet: bool) void {
            if (!@hasDecl(T, "update")) return;
            const w = worldOf(s);
            const pool = w.pool(T);
            const player = comptime controlled(T);
            var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = @intCast(slot), .quiet = quiet, .me = player and slot == s.me };
            if (player) {
                c.input = s.inputs[slot];
                if (!quiet and c.input.seen != 0) c.seen = past(s, c.input.seen);
            }
            pool.items[slot].update(&c, s.dt);
            if (c.removed and !quiet) pool.remove(slot);
        }
        fn tick(s: *Shared) void {
            inline for (g.entities) |T| {
                // Entities spawned during this tick start on the next one.
                const alive = worldOf(s).pool(T).alive;
                for (alive, 0..) |a, i| if (a) update(s, T, i, false);
            }
            deliver(s);
        }
        /// The world after tick `wanted`. A slower connection than we remember gets the oldest world we have.
        fn past(s: *Shared, wanted: u32) *W {
            const newest = s.tick -% 1;
            var t = std.math.clamp(wanted, newest -| (history_ticks - 1), newest);
            while (t < newest) : (t += 1) if (history_tick[t % history_ticks] == t) return history[t % history_ticks].world();
            return worldOf(s);
        }
        fn predict(s: *Shared) void {
            inline for (g.entities) |T| if (controlled(T) and s.me < T.capacity) {
                const pool = worldOf(s).pool(T);
                const old = before.world().pool(T);
                old.items[s.me] = pool.items[s.me];
                old.alive[s.me] = pool.alive[s.me];
                old.version[s.me] = pool.version[s.me];
                if (pool.alive[s.me]) update(s, T, s.me, true);
            };
        }

        /// Handlers may send more events. Those are delivered too, until the queue has been emptied or is full.
        fn deliver(s: *Shared) void {
            const w = worldOf(s);
            var at: usize = 0;
            while (at < w.events.count) : (at += 1) {
                const e = w.events.items[at];
                inline for (g.entities, 0..) |T, ti| if (e.to_kind == ti) {
                    inline for (g.events, 0..) |E, ei| if (e.kind == ei) {
                        const handler = "on_" ++ comptime worlds.shortName(E);
                        if (@hasDecl(T, handler)) {
                            const pool = w.pool(T);
                            if (pool.get(.{ .slot = e.slot, .version = e.version })) |it| {
                                var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = e.slot };
                                @field(T, handler)(it, &c, std.mem.bytesToValue(E, e.data[0..@sizeOf(E)]));
                                if (c.removed) pool.remove(e.slot);
                            }
                        }
                    };
                };
            }
            s.dropped += w.events.lost;
            w.events.count = 0;
            w.events.lost = 0;
        }

        // ---- drawing ---------------------------------------------------------------------------------

        fn view(s: *Shared) void {
            const w = worldOf(s);
            s.box_count = s.level_count;
            s.body_count = 0;
            s.panel_count = 0;
            s.sky = .{ 0, 9, 1 };
            inline for (g.entities, 0..) |T, ti| if (@hasDecl(T, "view")) {
                const player = comptime controlled(T);
                for (0..T.capacity) |i| {
                    const me = player and i == s.me;
                    const remote = from_server and !me;
                    const now = (if (remote) others[1].world() else w).pool(T);
                    const then = (if (remote) others[0].world() else before.world()).pool(T);
                    if (!now.alive[i]) continue;
                    const steady = then.alive[i] and then.version[i] == now.version[i];
                    const shown = if (steady) between(T, &then.items[i], &now.items[i], if (remote) s.blend_others else s.blend) else now.items[i];
                    var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = @intCast(i), .quiet = true, .me = me, .key = @intCast(ti << 16 | i) };
                    shown.view(&c);
                }
            };
        }
        /// Positions and angles glide between two ticks. Anything that jumps far, such as a respawn, does not.
        fn between(comptime T: type, a: *const T, b: *const T, t: f32) T {
            var out = b.*;
            const info = @typeInfo(T).@"struct";
            inline for (info.field_names, info.field_types) |name, F| {
                const x = @field(a, name);
                const y = @field(b, name);
                if (F == f32 and comptime listed(T, "angle_fields", name)) {
                    const turn = @mod(y - x + std.math.pi, 2 * std.math.pi) - std.math.pi;
                    @field(out, name) = x + turn * t;
                } else if (F == [3]f32 or F == [2]f32) {
                    const V = @Vector(@typeInfo(F).array.len, f32);
                    const from: V = x;
                    const to: V = y;
                    if (math.length(to - from) < 3) @field(out, name) = from + (to - from) * @as(V, @splat(t));
                }
            }
            return out;
        }
    };
}
