//! What compiled game code can use. The game compiler emits calls to this file, and the engine talks to the
//! game only through `Shared`, which has the same layout in both programs.
const std = @import("std");

pub const V2 = @Vector(2, f32);
pub const V3 = @Vector(3, f32);

// ---- maths -------------------------------------------------------------------------------------------

pub fn dot(a: anytype, b: @TypeOf(a)) f32 {
    return @reduce(.Add, a * b);
}
pub fn length(v: anytype) f32 {
    return @sqrt(dot(v, v));
}
/// The same direction with length 1. A zero vector stays zero, so callers never divide by nothing.
pub fn normalize(v: anytype) @TypeOf(v) {
    const l = length(v);
    return if (l > 1e-6) v / @as(@TypeOf(v), @splat(l)) else @splat(0);
}
pub fn cross(a: V3, b: V3) V3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
pub fn clamp(v: f32, low: f32, high: f32) f32 {
    return @max(low, @min(high, v));
}
/// Moves `from` toward `to` by at most `step`, without passing it.
pub fn approach(from: anytype, to: @TypeOf(from), step: f32) @TypeOf(from) {
    if (@TypeOf(from) == f32) return if (@abs(to - from) <= step) to else from + std.math.sign(to - from) * step;
    const d = to - from;
    const l = length(d);
    return if (l <= step) to else from + d * @as(@TypeOf(from), @splat(step / l));
}
/// Direction a camera looks in. Yaw 0 looks along -z, and positive yaw turns left. Positive pitch looks up.
pub fn aim(yaw: f32, pitch: f32) V3 {
    return .{ -@sin(yaw) * @cos(pitch), @sin(pitch), -@cos(yaw) * @cos(pitch) };
}

// ---- entities ----------------------------------------------------------------------------------------

pub fn Id(comptime _: type) type {
    return extern struct {
        slot: u16 = none,
        version: u16 = 0,
        pub const none: u16 = 0xffff;
        pub fn eql(a: @This(), b: @This()) bool {
            return a.slot == b.slot and a.version == b.version;
        }
    };
}

/// A fixed number of places for one kind of entity. Ids outlive their entity safely: looking one up after the
/// entity is gone gives null instead of whatever took its place.
pub fn Pool(comptime T: type, comptime size: u16) type {
    return extern struct {
        const Self = @This();
        pub const Item = T;
        pub const capacity = size;
        items: [size]T,
        version: [size]u16,
        alive: [size]bool,

        pub fn get(self: *Self, id: Id(T)) ?*T {
            if (id.slot >= size or !self.alive[id.slot] or self.version[id.slot] != id.version) return null;
            return &self.items[id.slot];
        }
        pub fn idOf(self: *const Self, slot: usize) Id(T) {
            return .{ .slot = @intCast(slot), .version = self.version[slot] };
        }
        /// Returns null when every place is taken.
        pub fn spawn(self: *Self, value: T) ?Id(T) {
            for (&self.alive, 0..) |*a, i| if (!a.*) {
                self.place(i, value);
                return self.idOf(i);
            };
            return null;
        }
        pub fn place(self: *Self, slot: usize, value: T) void {
            self.alive[slot] = true;
            self.version[slot] +%= 1;
            self.items[slot] = value;
        }
        pub fn remove(self: *Self, slot: usize) void {
            self.alive[slot] = false;
        }
    };
}

/// Events sent this tick. They are delivered after every update, in the order they were sent.
pub fn Queue(comptime T: type, comptime size: u16) type {
    return extern struct {
        const Self = @This();
        count: u32,
        lost: u32,
        items: [size]T,
        pub fn push(self: *Self, e: T) void {
            if (self.count == size) {
                self.lost += 1;
                return;
            }
            self.items[self.count] = e;
            self.count += 1;
        }
    };
}

// ---- the level ---------------------------------------------------------------------------------------

pub const Block = extern struct {
    center: [3]f32,
    size: [3]f32,
    color: [3]f32,
};

/// A solid shape without dents: everything behind all of its faces. These come from a map file.
pub const Solid = extern struct {
    low: [3]f32,
    first: u32,
    high: [3]f32,
    /// The highest bit is set when it stops players but not bullets.
    faces: u32,
    fn count(s: Solid) u32 {
        return s.faces & 0x7fff_ffff;
    }
};
pub const Face = extern struct { normal: [3]f32, far: f32 };
pub const Start = extern struct { position: [3]f32, yaw: f32, team: u32, unused: [3]u32 };

/// The map file in use. When there is one, it takes the place of the blocks in the scene.
pub var map: struct { solids: []const Solid = &.{}, faces: []const Face = &.{} } = .{};

// ---- a world of blocks ---------------------------------------------------------------------------------

/// How one kind of block looks. Kind 0 is air and has no entry in the game's list.
pub const Kind = extern struct {
    color: [3]f32,
    glow: f32,
    surface: u32,
    unused: [3]u32 = @splat(0),

    const glass = 17;
    const water = 18;
    /// Light and eyes go through.
    pub fn clear(k: Kind) bool {
        return k.surface == glass or k.surface == water;
    }
    pub fn solid(k: Kind) bool {
        return k.surface != water;
    }
};
pub const Change = extern struct { cell: u32, now: u8, before: u8, unused: u16 = 0 };

/// Every block is one metre. The middle of the world is at x 0 and z 0, and its floor at y 0.
pub const Cells = struct {
    size: [3]i32 = .{ 0, 0, 0 },
    kinds: [*]const Kind = undefined,
    at: [*]u8 = undefined,

    pub fn of(s: *Shared) Cells {
        return .{ .size = .{ @intCast(s.grid[0]), @intCast(s.grid[1]), @intCast(s.grid[2]) }, .kinds = &s.kinds, .at = &s.cells };
    }
    pub fn total(c: Cells) usize {
        return @intCast(c.size[0] * c.size[1] * c.size[2]);
    }
    /// Columns lie in one piece, because most work goes up or down.
    pub fn index(c: Cells, x: i32, y: i32, z: i32) u32 {
        return @intCast(y + c.size[1] * (x + c.size[0] * z));
    }
    pub fn holds(c: Cells, x: i32, y: i32, z: i32) bool {
        return x >= 0 and y >= 0 and z >= 0 and x < c.size[0] and y < c.size[1] and z < c.size[2];
    }
    /// Outside the world everything is air.
    pub fn get(c: Cells, x: i32, y: i32, z: i32) u8 {
        return if (c.holds(x, y, z)) c.at[c.index(x, y, z)] else 0;
    }
    /// For walking. Nobody falls out of the world, and nobody walks out of it.
    fn wall(c: Cells, x: i32, y: i32, z: i32) bool {
        if (y >= c.size[1]) return false;
        if (!c.holds(x, y, z)) return true;
        const k = c.at[c.index(x, y, z)];
        return k != 0 and c.kinds[k].solid();
    }
    pub fn corner(c: Cells) V3 {
        return .{ @as(f32, @floatFromInt(c.size[0])) * -0.5, 0, @as(f32, @floatFromInt(c.size[2])) * -0.5 };
    }
    pub fn place(c: Cells, p: V3) [3]i32 {
        const q = @floor(std.math.clamp(p - c.corner(), @as(V3, @splat(-1e6)), @as(V3, @splat(1e6))));
        return .{ @intFromFloat(q[0]), @intFromFloat(q[1]), @intFromFloat(q[2]) };
    }
    fn middle(c: Cells, at: [3]i32) V3 {
        return c.corner() + V3{ @floatFromInt(at[0]), @floatFromInt(at[1]), @floatFromInt(at[2]) } + @as(V3, @splat(0.5));
    }
    /// The first solid block along a ray: goes from one block to the next.
    fn ray(c: Cells, from: V3, direction: V3, reach: f32) ?struct { far: f32, at: [3]i32, before: [3]i32 } {
        var at = c.place(from);
        var before = at;
        const start: [3]f32 = from - c.corner();
        const way: [3]f32 = direction;
        var next: [3]f32 = undefined;
        var each: [3]f32 = undefined;
        for (0..3) |i| {
            each[i] = if (@abs(way[i]) < 1e-9) std.math.inf(f32) else 1 / @abs(way[i]);
            const inside = start[i] - @floor(start[i]);
            next[i] = if (@abs(way[i]) < 1e-9) std.math.inf(f32) else (if (way[i] > 0) 1 - inside else inside) * each[i];
        }
        var far_: f32 = 0;
        while (far_ <= reach) {
            const k = c.get(at[0], at[1], at[2]);
            if (k != 0 and c.kinds[k].solid()) return .{ .far = far_, .at = at, .before = before };
            const axis: usize = if (next[0] < next[1] and next[0] < next[2]) 0 else if (next[1] < next[2]) 1 else 2;
            before = at;
            far_ = next[axis];
            next[axis] += each[axis];
            at[axis] += if (way[axis] > 0) 1 else -1;
        }
        return null;
    }
};
pub var cells: Cells = .{};

pub const BlockHit = extern struct { distance: f32 = 0, place: [3]f32 = @splat(0), before: [3]f32 = @splat(0) };
pub fn blockAt(comptime Kinds: type, position: V3) Kinds {
    const at = cells.place(position);
    return @fromBackingInt(@intCast(cells.get(at[0], at[1], at[2])));
}
pub fn rayBlock(from: V3, direction: V3, reach: f32) ?BlockHit {
    const hit = cells.ray(from, direction, reach) orelse return null;
    return .{ .distance = hit.far, .place = cells.middle(hit.at), .before = cells.middle(hit.before) };
}
/// The column being filled. Several are filled at the same time.
pub threadlocal var column: []u8 = &.{};
/// Fills from height `from` up to `to`, over what was there.
pub fn layer(from: f32, to: f32, kind: anytype) void {
    const top: f32 = @floatFromInt(column.len);
    const a: usize = @intFromFloat(clamp(@round(from), 0, top));
    const b: usize = @intFromFloat(clamp(@round(to), 0, top));
    if (b > a) @memset(column[a..b], @backingInt(kind));
}
/// Smooth random hills from 0 to 1, always the same for the same point. One hill is about one unit wide.
pub fn noise(point: V3) f32 {
    const low = @floor(point);
    const f = point - low;
    const s = f * f * (@as(V3, @splat(3)) - @as(V3, @splat(2)) * f);
    const i: @Vector(3, i32) = @intFromFloat(low);
    var sum: f32 = 0;
    inline for (0..8) |k| {
        const o = [3]i32{ k & 1, k >> 1 & 1, k >> 2 };
        var h: u32 = @bitCast((i[0] + o[0]) *% 374761393 +% (i[1] + o[1]) *% 668265263 +% (i[2] + o[2]) *% 1274126177);
        h = (h ^ h >> 13) *% 1103515245;
        h ^= h >> 16;
        const w = (if (o[0] == 1) s[0] else 1 - s[0]) * (if (o[1] == 1) s[1] else 1 - s[1]) * (if (o[2] == 1) s[2] else 1 - s[2]);
        sum += w * @as(f32, @floatFromInt(h & 0xffffff)) / 0xffffff;
    }
    return sum;
}

/// What is near a moving box, picked once per move.
const Near = struct {
    blocks: []const Block,
    cubes: [128]Block = undefined,
    cube_count: usize = 0,
    solids: [96]u16 = undefined,
    count: usize = 0,

    fn around(level: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Near {
        var n: Near = .{ .blocks = if (map.solids.len > 0) &.{} else level };
        const way = @abs(velocity) * @as(V3, @splat(dt)) + size * @as(V3, @splat(0.5)) + V3{ 0.05, step_up + 0.05, 0.05 };
        for (map.solids, 0..) |s, i| {
            if (@reduce(.Or, @as(V3, s.low) > position + way) or @reduce(.Or, @as(V3, s.high) < position - way)) continue;
            if (n.count == n.solids.len) break;
            n.solids[n.count] = @intCast(i);
            n.count += 1;
        }
        if (cells.size[0] > 0) {
            const low = cells.place(position - way);
            const high = cells.place(position + way);
            var x = low[0];
            while (x <= high[0]) : (x += 1) {
                var z = low[2];
                while (z <= high[2]) : (z += 1) {
                    var y = low[1];
                    while (y <= high[1]) : (y += 1) if (cells.wall(x, y, z) and n.cube_count < n.cubes.len) {
                        n.cubes[n.cube_count] = .{ .center = cells.middle(.{ x, y, z }), .size = .{ 1, 1, 1 }, .color = @splat(0) };
                        n.cube_count += 1;
                    };
                }
            }
        }
        return n;
    }
};
/// How far a box must go back along `axis` to leave a solid, or null when they do not touch. `back` is 1 or -1.
fn leaves(s: Solid, position: V3, size: V3, axis: usize, back: f32) ?f32 {
    const half = size * @as(V3, @splat(0.5));
    if (@reduce(.Or, position + half <= @as(V3, s.low)) or @reduce(.Or, position - half >= @as(V3, s.high))) return null;
    var best = std.math.inf(f32);
    for (map.faces[s.first..][0..s.count()]) |f| {
        const n: V3 = f.normal;
        const inside = f.far + dot(@abs(n), half) - dot(n, position);
        if (inside <= 1e-4) return null;
        const along = @as([3]f32, f.normal)[axis] * back;
        if (along > 1e-3) best = @min(best, inside / along);
    }
    return best;
}

pub const Moved = extern struct {
    position: [3]f32 = @splat(0),
    velocity: [3]f32 = @splat(0),
    grounded: bool = false,
};

/// Moves an upright box through the level. It slides along what it touches and climbs steps up to `step_up`.
pub fn slide(blocks: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Moved {
    const level = Near.around(blocks, position, velocity, size, step_up, dt);
    const standing = velocity[1] <= 0 and touches(level, position - V3{ 0, 0.02, 0 }, size);
    var flat = push(level, position, velocity, size, dt);
    if (standing and !flat.grounded and step_up > 0) {
        // Walking down stairs or off a kerb: stay on the ground instead of flying off every step.
        const down = push(level, flat.position, V3{ 0, -step_up / dt, 0 }, size, dt);
        if (down.grounded) {
            flat.position = down.position;
            flat.velocity[1] = 0;
            flat.grounded = true;
        }
    }
    // Only try to climb when walking into something, never in the air.
    const wanted = velocity[0] * velocity[0] + velocity[2] * velocity[2];
    const got = flat.velocity[0] * flat.velocity[0] + flat.velocity[2] * flat.velocity[2];
    if (step_up <= 0 or got >= wanted * 0.999 or !touches(level, position - V3{ 0, 0.02, 0 }, size)) return flat;
    const lift = V3{ 0, step_up, 0 };
    if (touches(level, position + lift, size)) return flat;
    var high = push(level, position + lift, V3{ velocity[0], 0, velocity[2] }, size, dt);
    const down = push(level, high.position, V3{ 0, -(step_up + 0.02) / dt, 0 }, size, dt);
    const flat_far = far(position, flat.position);
    if (!down.grounded or far(position, down.position) <= flat_far + 1e-5) return flat;
    high.position = down.position;
    high.grounded = true;
    flat = high;
    return flat;
}
fn far(a: V3, b: V3) f32 {
    const d = b - a;
    return @sqrt(d[0] * d[0] + d[2] * d[2]);
}
fn overlaps(b: Block, position: V3, size: V3) bool {
    const reach = (@as(V3, b.size) + size) * @as(V3, @splat(0.5)) - @as(V3, @splat(1e-4));
    const d = @abs(position - @as(V3, b.center));
    return d[0] < reach[0] and d[1] < reach[1] and d[2] < reach[2];
}
fn touches(level: Near, position: V3, size: V3) bool {
    for (level.blocks) |b| if (overlaps(b, position, size)) return true;
    for (level.cubes[0..level.cube_count]) |b| if (overlaps(b, position, size)) return true;
    for (level.solids[0..level.count]) |i| if (leaves(map.solids[i], position, size, 1, 1) != null) return true;
    return false;
}
/// One axis at a time, up and down last, so walking along a wall never catches on it.
fn push(level: Near, from: V3, speed: V3, size: V3, dt: f32) Moved {
    var p = from;
    var v = speed;
    var grounded = false;
    inline for (.{ 0, 2, 1 }) |axis| {
        // Short moves, so nothing thin is passed through at high speed.
        const total = v[axis] * dt;
        const pieces = @max(1, @ceil(@abs(total) / @max(0.05, size[axis] * 0.5)));
        var left = pieces;
        while (left > 0) : (left -= 1) {
            p[axis] += total / pieces;
            for (level.solids[0..level.count]) |i| {
                const back: f32 = if (total > 0) -1 else 1;
                const out = leaves(map.solids[i], p, size, axis, back) orelse continue;
                // Never thrown further than this step went: anything more was already stuck before it.
                p[axis] += back * @min(out, @abs(total / pieces) + 0.02);
                if (axis == 1 and total < 0) grounded = true;
                v[axis] = 0;
                left = 1;
            }
            inline for (.{ level.blocks, level.cubes[0..level.cube_count] }) |list| for (list) |b| {
                if (!overlaps(b, p, size)) continue;
                const reach = (b.size[axis] + size[axis]) * 0.5;
                p[axis] = if (total > 0) b.center[axis] - reach else b.center[axis] + reach;
                if (axis == 1 and total < 0) grounded = true;
                v[axis] = 0;
                left = 1;
            };
        }
    }
    return .{ .position = p, .velocity = v, .grounded = grounded };
}

/// Distance along a ray to an upright box, or null when it misses. `direction` must have length 1.
pub fn rayBox(from: V3, direction: V3, center: V3, size: V3) ?f32 {
    const half = size * @as(V3, @splat(0.5));
    var near: f32 = 0;
    var leave: f32 = std.math.inf(f32);
    inline for (0..3) |i| {
        const o = from[i] - center[i];
        if (@abs(direction[i]) < 1e-8) {
            if (@abs(o) > half[i]) return null;
        } else {
            const a = (-half[i] - o) / direction[i];
            const b = (half[i] - o) / direction[i];
            near = @max(near, @min(a, b));
            leave = @min(leave, @max(a, b));
        }
    }
    return if (near <= leave) near else null;
}
fn raySolid(s: Solid, from: V3, direction: V3) ?f32 {
    var near: f32 = 0;
    var leave: f32 = std.math.inf(f32);
    for (map.faces[s.first..][0..s.count()]) |f| {
        const out = dot(@as(V3, f.normal), from) - f.far;
        const speed = dot(@as(V3, f.normal), direction);
        if (@abs(speed) < 1e-8) {
            if (out > 0) return null;
        } else if (speed < 0) near = @max(near, -out / speed) else leave = @min(leave, -out / speed);
    }
    return if (near <= leave) near else null;
}
/// Distance to the first wall, or `reach` when nothing is in the way.
pub fn rayLevel(level: []const Block, from: V3, direction: V3, reach: f32) f32 {
    var best = reach;
    if (cells.size[0] > 0) if (cells.ray(from, direction, reach)) |hit| {
        best = @min(best, hit.far);
    };
    if (map.solids.len == 0) for (level) |b| if (rayBox(from, direction, b.center, b.size)) |d| {
        best = @min(best, d);
    };
    for (map.solids) |s| if (s.faces >> 31 == 0) {
        const low: V3 = s.low;
        const high: V3 = s.high;
        const at = rayBox(from, direction, (low + high) * @as(V3, @splat(0.5)), high - low) orelse continue;
        if (at < best) best = @min(best, raySolid(s, from, direction) orelse continue);
    };
    return best;
}

// ---- between the engine and the game -----------------------------------------------------------------

pub const max_players = 64;
pub const max_boxes = 131_072;
pub const max_message = 64 * 1024;
pub const max_solids = 8192;
pub const max_bodies = 128;
pub const max_cells = 8 * 1024 * 1024;
pub const max_kinds = 64;
pub const max_changes = 256 * 1024;
pub const max_panels = 64;

pub const Input = extern struct {
    /// x is right, y is forward, each from -1 to 1.
    move: [2]f32 = @splat(0),
    yaw: f32 = 0,
    pitch: f32 = 0,
    jump: bool = false,
    crouch: bool = false,
    fire: bool = false,
    reload: bool = false,
    use: bool = false,
    /// The number key pressed last, or where the mouse wheel stands: 0 to 8.
    pick: f32 = 0,
    /// The server tick this player was looking at when pressing the keys. Zero means the current one.
    seen: u32 = 0,
};

/// One box to draw. The GPU reads this array directly.
pub const DrawBox = extern struct {
    center: [3]f32,
    yaw: f32,
    size: [3]f32,
    /// Red, green, blue as 0xBBGGRR.
    color: u32,
    /// Tilts the front, which looks along -z, upward.
    pitch: f32 = 0,
    unused: [3]f32 = @splat(0),
};

/// One character to draw. The engine moves its bones, hair and face.
pub const DrawBody = extern struct {
    feet: [3]f32,
    yaw: f32,
    velocity: [3]f32,
    pitch: f32,
    /// Tells characters apart from one picture to the next.
    key: u32,
    model: u32,
    /// An expression by number, and how far the mouth is open from talking.
    mood: u32 = 255,
    talk: f32 = 0,
    grounded: bool,
    crouch: bool,
    dead: bool,
    armed: bool,
};

/// A flat rectangle on the screen. The middle is 0, and the screen is 1 high with up as plus.
pub const Panel = extern struct { center: [2]f32, size: [2]f32, color: [3]f32, unused: u32 = 0 };

pub const Camera = extern struct {
    position: [3]f32 = .{ 0, 2, 6 },
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// Top to bottom, in radians.
    view: f32 = 1.2,
};

pub const Command = enum(u32) {
    /// Start a fresh world.
    start,
    /// One step for every entity, using `inputs`.
    tick,
    /// One step for the entity in `me` only. Used to predict our own player.
    predict,
    /// Fill `camera` and `boxes` for the player in `me`.
    view,
    /// Write what other computers need to know into `message`.
    save,
    /// Replace the world with the one in `message`.
    load,
    /// Everyone except our own player is drawn moving toward the world in `message`. It does not change the world.
    show,
    /// Give a joining player the place in `me`, or free it.
    join,
    leave,
};

/// Describes one stored field, so a new build of the game can pick up a world saved by an older build.
pub const Field = extern struct {
    entity: [32]u8,
    name: [32]u8,
    type: [64]u8,
    /// From the start of the world to this field in the first entity, then `stride` bytes to the next one.
    offset: u32,
    size: u32,
    stride: u32,
    count: u32,
};
pub const max_fields = 512;

pub const Shared = extern struct {
    /// The engine raises `asked` to run `command`. The game sets `answered` to the same number when it is done.
    asked: u32,
    answered: u32,
    /// Goes up each time a game program has started and can take commands.
    ready: u32,
    command: Command,
    me: u32,
    dt: f32,
    tick: u32,
    /// How far between the last two ticks to draw our own player, from 0 to 1, and everyone else.
    blend: f32,
    blend_others: f32,
    inputs: [max_players]Input,
    camera: Camera,
    box_count: u32,
    /// Characters the engine has loaded, and the ones to draw now.
    model_count: u32,
    body_count: u32,
    bodies: [max_bodies]DrawBody,
    /// Seconds since the match began.
    clock: f32,
    /// Added to it, to look at another time of day.
    clock_from: f32,
    /// Where the sun is: its yaw, its height in radians, and dust from 0 to 1. Height 9 means nobody chose.
    sky: [3]f32,
    panel_count: u32,
    panels: [max_panels]Panel,
    /// Boxes [0..level_count] never change after `start`.
    level_count: u32,
    message_len: u32,
    message: [max_message]u8,
    boxes: [max_boxes]DrawBox,
    /// The layout of `world`, written by the game that last used it. Zero fields means there is no world yet.
    field_count: u32,
    fields: [max_fields]Field,
    /// The same for every build with the same networked data. Computers with different numbers cannot play together.
    layout: u64,
    /// Events and entities that did not fit. Anything but zero means a limit in the game is too small.
    dropped: u32,
    /// The part of `world` that lasts from tick to tick. The engine keeps a copy, in case a tick crashes halfway.
    state_start: u32,
    state_size: u32,
    /// From the map file. The engine fills these before the game starts.
    solid_count: u32,
    face_count: u32,
    start_count: u32,
    solids: [max_solids]Solid,
    faces: [max_solids * 12]Face,
    starts: [64]Start,
    /// The world of blocks. Zeros when the game has none.
    grid: [3]u32,
    /// Goes up when all cells may have changed at once. Single changes are in `changes`.
    grid_version: u32,
    /// The same on every computer that built the same world.
    grid_hash: u64,
    change_count: u32,
    kinds: [max_kinds]Kind,
    /// Everything players changed since the world was made, in order.
    changes: [max_changes]Change,
    cells: [max_cells]u8,
    /// The game's own memory. Its layout belongs to the compiled game.
    world: [8 * 1024 * 1024]u8 align(64),

    /// Changes one block, in a way that others can follow.
    pub fn setCell(self: *Shared, cell: u32, kind: u8) void {
        if (cell >= self.grid[0] * self.grid[1] * self.grid[2] or kind >= max_kinds or self.cells[cell] == kind) return;
        if (self.change_count == max_changes) {
            self.dropped += 1;
            return;
        }
        self.changes[self.change_count] = .{ .cell = cell, .now = kind, .before = self.cells[cell] };
        self.cells[cell] = kind;
        @atomicStore(u32, &self.change_count, self.change_count + 1, .release);
    }

    pub fn box(self: *Shared, center: V3, size: V3, yaw: f32, pitch: f32, color: V3) void {
        if (self.box_count == max_boxes) return;
        self.boxes[self.box_count] = .{ .center = center, .yaw = yaw, .size = size, .color = pack(color), .pitch = pitch };
        self.box_count += 1;
    }
};
pub fn pack(color: V3) u32 {
    const c: @Vector(3, u32) = @intFromFloat(@min(@max(color, @as(V3, @splat(0))), @as(V3, @splat(1))) * @as(V3, @splat(255)));
    return c[0] | c[1] << 8 | c[2] << 16;
}
