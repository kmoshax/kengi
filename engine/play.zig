//! Runs compiled game code: owns the world, calls each entity, delivers events, and turns the world into
//! network messages. It is compiled into the game program, together with the generated `game.zig`.
const std = @import("std");
const kit = @import("kit");

const max_events = 4096;
const event_bytes = 64;

const Event = extern struct {
    data: [event_bytes]u8 align(16),
    kind: u16,
    to_kind: u16,
    slot: u16,
    version: u16,
};

/// What a single entity function may use.
pub fn Context(comptime g: type) type {
    return struct {
        const Self = @This();
        world: *World(g),
        shared: *kit.Shared,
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
            comptime std.debug.assert(@sizeOf(E) <= event_bytes);
            const queue = &c.world.events;
            if (queue.count == max_events) {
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
        pub fn spawnPoint(c: *const Self, n: f32) kit.V3 {
            const starts = c.shared.starts[0..c.shared.start_count];
            if (starts.len > 0) return starts[@as(usize, @intFromFloat(@max(0, n))) % starts.len].position;
            if (g.spawns.len == 0) return .{ 0, 2, 0 };
            return g.spawns[@as(usize, @intFromFloat(@max(0, n))) % g.spawns.len];
        }
        pub fn camera(c: *Self, position: kit.V3, yaw: f32, pitch: f32) void {
            c.shared.camera = .{ .position = position, .yaw = yaw, .pitch = pitch };
        }
        /// How many characters were loaded. With none, the game draws something simpler.
        pub fn characters(c: *const Self) f32 {
            return @floatFromInt(c.shared.model_count);
        }
        pub fn character(
            c: *Self,
            model: f32,
            feet: kit.V3,
            yaw: f32,
            pitch: f32,
            velocity: kit.V3,
            grounded: bool,
            crouch: bool,
            dead: bool,
            armed: bool,
        ) void {
            const s = c.shared;
            if (s.model_count == 0 or s.body_count == kit.max_bodies) return;
            s.bodies[s.body_count] = .{
                .feet = feet,
                .yaw = yaw,
                .velocity = velocity,
                .pitch = pitch,
                .key = c.key,
                .model = @as(u32, @intFromFloat(@max(0, model))) % s.model_count,
                .grounded = grounded,
                .crouch = crouch,
                .dead = dead,
                .armed = armed,
            };
            s.body_count += 1;
        }
        pub fn putBlock(c: *Self, position: kit.V3, kind: anytype) void {
            // Our own computer only guesses where we walk. Blocks change when the server says so.
            if (c.quiet) return;
            const at = kit.cells.place(position);
            if (kit.cells.holds(at[0], at[1], at[2])) c.shared.setCell(kit.cells.index(at[0], at[1], at[2]), @backingInt(kind));
        }
        pub fn clock(c: *const Self) f32 {
            return c.shared.clock + c.shared.clock_from;
        }
        pub fn sky(c: *Self, yaw: f32, height: f32, dust: f32) void {
            c.shared.sky = .{ yaw, height, kit.clamp(dust, 0, 1) };
        }
        pub fn panel(c: *Self, center: kit.V2, size: kit.V2, color: kit.V3) void {
            const s = c.shared;
            if (s.panel_count == kit.max_panels) return;
            s.panels[s.panel_count] = .{ .center = center, .size = size, .color = color };
            s.panel_count += 1;
        }
        pub fn box(c: *Self, center: kit.V3, size: kit.V3, yaw: f32, color: kit.V3) void {
            c.shared.box(center, size, yaw, 0, color);
        }
        pub fn boxAimed(c: *Self, center: kit.V3, size: kit.V3, yaw: f32, pitch: f32, color: kit.V3) void {
            c.shared.box(center, size, yaw, pitch, color);
        }
    };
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

fn indexOf(comptime list: anytype, comptime T: type) u16 {
    inline for (list, 0..) |Item, i| if (Item == T) return i;
    @compileError(@typeName(T) ++ " is not listed in game.zig");
}

/// Every pool, one after the other, at places fixed when the game is compiled.
fn World(comptime g: type) type {
    return struct {
        const Self = @This();
        events: kit.Queue(Event, max_events),

        const start = std.mem.alignForward(usize, @sizeOf(kit.Queue(Event, max_events)), 64);
        const size = offsetOf(g.entities.len);

        fn PoolOf(comptime i: usize) type {
            return kit.Pool(g.entities[i], g.entities[i].capacity);
        }
        fn offsetOf(comptime n: usize) usize {
            comptime {
                var at = start;
                for (0..n) |i| at = std.mem.alignForward(usize, at + @sizeOf(PoolOf(i)), 64);
                return at;
            }
        }
        fn pool(self: *Self, comptime T: type) *kit.Pool(T, T.capacity) {
            const bytes: [*]align(64) u8 = @ptrCast(@alignCast(self));
            return @ptrCast(@alignCast(bytes + comptime offsetOf(indexOf(g.entities, T))));
        }
    };
}

fn isLocal(comptime T: type, comptime name: []const u8) bool {
    return listed(T, "local_fields", name);
}
fn listed(comptime T: type, comptime list: []const u8, comptime name: []const u8) bool {
    if (@hasDecl(T, list)) for (@field(T, list)) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

pub fn Game(comptime g: type) type {
    return struct {
        const W = World(g);
        const Ctx = Context(g);
        comptime {
            if (W.size > @sizeOf(@FieldType(kit.Shared, "world"))) @compileError("the world is too big");
            if (message_size > kit.max_message) @compileError("the networked world is too big for one message");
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

        fn worldOf(s: *kit.Shared) *W {
            return @ptrCast(@alignCast(&s.world));
        }

        /// Called once when the game program starts, also after a code change.
        pub fn attach(s: *kit.Shared) void {
            readKinds(s);
            kit.map = .{ .solids = s.solids[0..s.solid_count], .faces = s.faces[0..s.face_count] };
            if (s.field_count == 0) start(s) else if (!sameFields(s)) adopt(s);
            // Events of a tick that crashed halfway must not arrive a second time.
            worldOf(s).events.count = 0;
            s.state_start = W.start;
            s.state_size = W.size - W.start;
            writeFields(s);
            s.layout = layout;
            before.keep(worldOf(s));
            writeLevel(s);
        }

        pub fn run(s: *kit.Shared) void {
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
                .save => save(s),
                .load => load(s, worldOf(s)),
                .show => {
                    from_server = true;
                    others[0].keep(others[1].world());
                    load(s, others[1].world());
                },
                .join => join(s),
                .leave => leave(s),
            }
        }

        fn start(s: *kit.Shared) void {
            @memset(s.world[0..W.size], 0);
            before = .{};
            history_tick = @splat(0);
            from_server = false;
            s.dropped = 0;
            build(s);
            writeLevel(s);
        }
        fn readKinds(s: *kit.Shared) void {
            if (!@hasDecl(g, "blocks")) return;
            s.kinds[0] = .{ .color = @splat(0), .glow = 0, .surface = 0 };
            for (g.blocks.kinds, s.kinds[1..][0..g.blocks.kinds.len]) |k, *to| to.* = k;
            if (s.field_count != 0 and !std.mem.eql(u32, &s.grid, &g.blocks.size)) build(s);
            kit.cells = .of(s);
        }
        /// Makes the world of blocks, with a few threads.
        fn build(s: *kit.Shared) void {
            if (!@hasDecl(g, "blocks")) return;
            s.grid = g.blocks.size;
            kit.cells = .of(s);
            @memset(s.cells[0..kit.cells.total()], 0);
            var threads: [4]?std.Thread = @splat(null);
            for (&threads, 0..) |*t, i| t.* = std.Thread.spawn(.{}, buildPart, .{ s, i, threads.len }) catch blk: {
                buildPart(s, i, threads.len);
                break :blk null;
            };
            for (threads) |t| if (t) |x| x.join();
            s.change_count = 0;
            s.grid_hash = std.hash.Wyhash.hash(0, s.cells[0..kit.cells.total()]);
            s.grid_version += 1;
        }
        fn buildPart(s: *kit.Shared, first: usize, every: usize) void {
            const high = s.grid[1];
            var z = first;
            while (z < s.grid[2]) : (z += every) for (0..s.grid[0]) |x| {
                kit.column = s.cells[high * (x + s.grid[0] * z) ..][0..high];
                g.blocks.column(@as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(s.grid[0] / 2)) + 0.5, @as(f32, @floatFromInt(z)) - @as(f32, @floatFromInt(s.grid[2] / 2)) + 0.5);
            };
        }
        fn writeLevel(s: *kit.Shared) void {
            s.box_count = 0;
            if (s.solid_count == 0) for (g.level) |b| s.box(b.center, b.size, 0, 0, b.color);
            s.level_count = s.box_count;
        }

        fn join(s: *kit.Shared) void {
            const w = worldOf(s);
            inline for (g.entities) |T| if (@hasDecl(T, "controlled") and T.controlled and s.me < T.capacity) {
                const pool = w.pool(T);
                pool.place(s.me, .{});
                var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = @intCast(s.me) };
                if (@hasDecl(T, "join")) pool.items[s.me].join(&c);
            };
        }
        fn leave(s: *kit.Shared) void {
            inline for (g.entities) |T| if (@hasDecl(T, "controlled") and T.controlled and s.me < T.capacity) worldOf(s).pool(T).remove(s.me);
        }

        fn update(s: *kit.Shared, comptime T: type, slot: usize, quiet: bool) void {
            if (!@hasDecl(T, "update")) return;
            const w = worldOf(s);
            const pool = w.pool(T);
            const controlled = @hasDecl(T, "controlled") and T.controlled;
            var c: Ctx = .{ .world = w, .seen = w, .shared = s, .slot = @intCast(slot), .quiet = quiet, .me = controlled and slot == s.me };
            if (controlled) {
                c.input = s.inputs[slot];
                if (!quiet and c.input.seen != 0) c.seen = past(s, c.input.seen);
            }
            pool.items[slot].update(&c, s.dt);
            if (c.removed and !quiet) pool.remove(slot);
        }
        fn tick(s: *kit.Shared) void {
            inline for (g.entities) |T| {
                // Entities spawned during this tick start on the next one.
                const alive = worldOf(s).pool(T).alive;
                for (alive, 0..) |a, i| if (a) update(s, T, i, false);
            }
            deliver(s);
        }
        /// The world after tick `wanted`. A slower connection than we remember gets the oldest world we have.
        fn past(s: *kit.Shared, wanted: u32) *W {
            const newest = s.tick -% 1;
            var t = std.math.clamp(wanted, newest -| (history_ticks - 1), newest);
            while (t < newest) : (t += 1) if (history_tick[t % history_ticks] == t) return history[t % history_ticks].world();
            return worldOf(s);
        }
        fn predict(s: *kit.Shared) void {
            inline for (g.entities) |T| if (@hasDecl(T, "controlled") and T.controlled and s.me < T.capacity) {
                const pool = worldOf(s).pool(T);
                const old = before.world().pool(T);
                old.items[s.me] = pool.items[s.me];
                old.alive[s.me] = pool.alive[s.me];
                old.version[s.me] = pool.version[s.me];
                if (pool.alive[s.me]) update(s, T, s.me, true);
            };
        }

        /// Handlers may send more events. Those are delivered too, until the queue has been emptied or is full.
        fn deliver(s: *kit.Shared) void {
            const w = worldOf(s);
            var at: usize = 0;
            while (at < w.events.count) : (at += 1) {
                const e = w.events.items[at];
                inline for (g.entities, 0..) |T, ti| if (e.to_kind == ti) {
                    inline for (g.events, 0..) |E, ei| if (e.kind == ei) {
                        const handler = "on_" ++ comptime shortName(E);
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

        fn view(s: *kit.Shared) void {
            const w = worldOf(s);
            s.box_count = s.level_count;
            s.body_count = 0;
            s.panel_count = 0;
            s.sky = .{ 0, 9, 1 };
            inline for (g.entities, 0..) |T, ti| if (@hasDecl(T, "view")) {
                const controlled = @hasDecl(T, "controlled") and T.controlled;
                for (0..T.capacity) |i| {
                    const me = controlled and i == s.me;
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
                    if (kit.length(to - from) < 3) @field(out, name) = from + (to - from) * @as(V, @splat(t));
                }
            }
            return out;
        }

        // ---- network ---------------------------------------------------------------------------------
        // Every place has a fixed position in the message, and empty places are zero. Two messages in a row are
        // then nearly equal, and the engine sends only the bytes that differ.

        const message_size = blk: {
            var n: usize = 0;
            for (g.entities) |T| n += (sentSize(T) + 3) * T.capacity;
            break :blk n;
        };
        fn sentSize(comptime T: type) usize {
            var n: usize = 0;
            const info = @typeInfo(T).@"struct";
            for (info.field_names, info.field_types) |name, F| if (!isLocal(T, name)) {
                n += @sizeOf(F);
            };
            return n;
        }
        fn save(s: *kit.Shared) void {
            var at: usize = 0;
            inline for (g.entities) |T| {
                const pool = worldOf(s).pool(T);
                const info = @typeInfo(T).@"struct";
                for (0..T.capacity) |i| {
                    s.message[at] = @intFromBool(pool.alive[i]);
                    @memcpy(s.message[at + 1 ..][0..2], std.mem.asBytes(&pool.version[i]));
                    at += 3;
                    if (!pool.alive[i]) @memset(s.message[at..][0..comptime sentSize(T)], 0);
                    inline for (info.field_names, info.field_types) |name, F| if (comptime !isLocal(T, name)) {
                        if (pool.alive[i]) @memcpy(s.message[at..][0..@sizeOf(F)], std.mem.asBytes(&@field(pool.items[i], name)));
                        at += @sizeOf(F);
                    };
                }
            }
            s.message_len = @intCast(at);
        }
        /// The engine only passes on messages from a server with the same `layout`, but bytes from a network are
        /// never trusted: a value that is not possible for its type leaves the field as it was.
        fn load(s: *kit.Shared, into: *W) void {
            if (s.message_len != message_size) return;
            var at: usize = 0;
            inline for (g.entities) |T| {
                const pool = into.pool(T);
                const info = @typeInfo(T).@"struct";
                for (0..T.capacity) |i| {
                    const version = std.mem.bytesToValue(u16, s.message[at + 1 ..][0..2]);
                    const alive = s.message[at] == 1;
                    if (alive and !(pool.alive[i] and pool.version[i] == version)) pool.items[i] = .{};
                    pool.alive[i] = alive;
                    pool.version[i] = version;
                    at += 3;
                    inline for (info.field_names, info.field_types) |name, F| if (comptime !isLocal(T, name)) {
                        if (alive) take(F, &@field(pool.items[i], name), s.message[at..][0..@sizeOf(F)]);
                        at += @sizeOf(F);
                    };
                }
            }
        }
        fn take(comptime F: type, to: *F, bytes: *const [@sizeOf(F)]u8) void {
            if (possible(F, bytes)) @memcpy(std.mem.asBytes(to), bytes);
        }

        // ---- changing the code while playing -----------------------------------------------------------

        const all_fields = blk: {
            @setEvalBranchQuota(200_000);
            var list: []const kit.Field = &.{};
            for (g.entities, 0..) |T, ti| {
                const P = W.PoolOf(ti);
                const base = W.offsetOf(ti);
                list = list ++ &[_]kit.Field{
                    field(shortName(T), "(version)", "u16", base + @offsetOf(P, "version"), 2, 2, T.capacity),
                    field(shortName(T), "(alive)", "bool", base + @offsetOf(P, "alive"), 1, 1, T.capacity),
                };
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, F| list = list ++ &[_]kit.Field{
                    field(shortName(T), name, describe(F), base + @offsetOf(P, "items") + @offsetOf(T, name), @sizeOf(F), @sizeOf(T), T.capacity),
                };
            }
            if (list.len > kit.max_fields) @compileError("too many fields");
            break :blk list[0..list.len].*;
        };
        fn field(
            comptime entity: []const u8,
            comptime name: []const u8,
            comptime kind: []const u8,
            offset: usize,
            size: usize,
            stride: usize,
            count: usize,
        ) kit.Field {
            return .{
                .entity = text(32, entity),
                .name = text(32, name),
                .type = text(64, kind),
                .offset = offset,
                .size = size,
                .stride = stride,
                .count = count,
            };
        }
        const layout: u64 = blk: {
            @setEvalBranchQuota(2_000_000);
            var h = std.hash.Fnv1a_64.init();
            for (g.entities) |T| {
                h.update(shortName(T) ++ std.fmt.comptimePrint("{d}", .{T.capacity}));
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, F| if (!isLocal(T, name)) h.update(name ++ ":" ++ describe(F) ++ ";");
            }
            break :blk h.final();
        };

        fn writeFields(s: *kit.Shared) void {
            for (all_fields, 0..) |f, i| s.fields[i] = f;
            s.field_count = all_fields.len;
        }
        fn sameFields(s: *kit.Shared) bool {
            if (s.field_count != all_fields.len) return false;
            for (all_fields, 0..) |f, i| if (!std.mem.eql(u8, std.mem.asBytes(&f), std.mem.asBytes(&s.fields[i]))) return false;
            return true;
        }
        /// Moves a world made by an older build into this build's layout. Fields are matched by entity, name and
        /// type. New fields get their start value, and fields that are gone are forgotten.
        fn adopt(s: *kit.Shared) void {
            // The box list is rebuilt anyway, so it can hold the old world meanwhile.
            const spare = std.mem.sliceAsBytes(s.boxes[0..]);
            const old_fields = s.fields;
            const old_count = @min(s.field_count, kit.max_fields);
            var used: usize = 0;
            for (old_fields[0..old_count]) |f| if (f.count > 0) {
                used = @max(used, f.offset + f.stride * (f.count - 1) + f.size);
            };
            if (used > spare.len or used > s.world.len) return start(s);
            @memcpy(spare[0..used], s.world[0..used]);
            @memset(s.world[0..W.size], 0);
            const w = worldOf(s);
            inline for (g.entities) |T| for (&w.pool(T).items) |*it| {
                it.* = .{};
            };
            for (all_fields) |to| for (old_fields[0..old_count]) |from| {
                if (!std.mem.eql(u8, &to.entity, &from.entity) or !std.mem.eql(u8, &to.name, &from.name) or !std.mem.eql(u8, &to.type, &from.type)) continue;
                for (0..@min(to.count, from.count)) |i| {
                    @memcpy(s.world[to.offset + i * to.stride ..][0..to.size], spare[from.offset + i * from.stride ..][0..to.size]);
                }
            };
        }
    };
}

fn text(comptime n: usize, comptime from: []const u8) [n]u8 {
    var out: [n]u8 = @splat(0);
    if (from.len <= n) {
        @memcpy(out[0..from.len], from);
    } else {
        // Too long to keep: a number made from the whole text still tells different ones apart.
        const h = std.fmt.comptimePrint("#{x}", .{std.hash.Fnv1a_64.hash(from)});
        @memcpy(out[0..h.len], h);
    }
    return out;
}
fn shortName(comptime T: type) []const u8 {
    const full = @typeName(T);
    return full[if (std.mem.lastIndexOfScalar(u8, full, '.')) |i| i + 1 else 0..];
}
/// The type and what is inside it, so that adding a value to an enum counts as a change.
fn describe(comptime F: type) []const u8 {
    return switch (@typeInfo(F)) {
        .@"enum" => |e| blk: {
            var out: []const u8 = "enum";
            for (e.field_names) |n| out = out ++ " " ++ n;
            break :blk out;
        },
        .array => |a| std.fmt.comptimePrint("[{d}]", .{a.len}) ++ describe(a.child),
        .@"struct" => |st| blk: {
            var out: []const u8 = @typeName(F) ++ "{";
            for (st.field_names, st.field_types) |n, T| out = out ++ n ++ ":" ++ describe(T) ++ ";";
            break :blk out ++ "}";
        },
        else => @typeName(F),
    };
}
fn possible(comptime F: type, bytes: *const [@sizeOf(F)]u8) bool {
    switch (@typeInfo(F)) {
        .bool => return bytes[0] <= 1,
        .@"enum" => |e| {
            const n = std.mem.bytesToValue(e.tag_type, bytes);
            inline for (e.field_names) |name| if (n == @backingInt(@field(F, name))) return true;
            return false;
        },
        .float => return std.math.isFinite(std.mem.bytesToValue(F, bytes)),
        .array => |a| {
            for (0..a.len) |i| if (!possible(a.child, bytes[i * @sizeOf(a.child) ..][0..@sizeOf(a.child)])) return false;
            return true;
        },
        .@"struct" => |st| {
            inline for (st.field_names, st.field_types) |name, T| if (!possible(T, bytes[@offsetOf(F, name)..][0..@sizeOf(T)])) return false;
            return true;
        },
        else => return true,
    }
}
