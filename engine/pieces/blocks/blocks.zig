//! A world of blocks. Every block is one metre. The middle of the world is at x 0 and z 0, and its floor at y 0.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const V3 = math.V3;

pub const layout = @import("layout.zig");
pub const Kind = layout.Kind;

/// As many as a byte can name, so no byte is a wrong kind.
pub const max_kinds = 256;

/// What a game says about its world of blocks, in the memory that it shares with the engine. Which block is where is in the
/// ledger, because that changes.
pub const Share = extern struct {
    /// In blocks. Zeros when there is no such world.
    size: [3]u32,
    kinds: [max_kinds]Kind,

    /// The world stays from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// `bytes` are those of the ledger.
    pub fn walls(self: *const Share, bytes: [*]u8) Cells {
        const size: @Vector(3, i32) = @intCast(@as(@Vector(3, u32), self.size));
        return .{ .size = size, .kinds = &self.kinds, .at = bytes };
    }
};

pub const Cells = struct {
    size: [3]i32 = .{ 0, 0, 0 },
    kinds: [*]const Kind = undefined,
    at: [*]u8 = undefined,

    pub fn total(self: Cells) usize {
        return @intCast(self.size[0] * self.size[1] * self.size[2]);
    }

    fn isEmpty(self: Cells) bool {
        return self.size[0] == 0;
    }

    /// Columns lie in one piece, because most work goes up or down.
    pub fn index(self: Cells, x: i32, y: i32, z: i32) u32 {
        return @intCast(y + self.size[1] * (x + self.size[0] * z));
    }

    /// The other way round.
    pub fn placeOf(self: Cells, cell: u32) [3]i32 {
        const number: i32 = @intCast(cell);
        const column = @divTrunc(number, self.size[1]);
        return .{ @mod(column, self.size[0]), @mod(number, self.size[1]), @divTrunc(column, self.size[0]) };
    }

    pub fn holds(self: Cells, x: i32, y: i32, z: i32) bool {
        return x >= 0 and y >= 0 and z >= 0 and x < self.size[0] and y < self.size[1] and z < self.size[2];
    }

    /// Outside the world everything is air.
    pub fn get(self: Cells, x: i32, y: i32, z: i32) u8 {
        return if (self.holds(x, y, z)) self.at[self.index(x, y, z)] else 0;
    }

    /// For walking. Nobody falls out of the world, and nobody walks out of it.
    pub fn wall(self: Cells, x: i32, y: i32, z: i32) bool {
        if (y >= self.size[1]) return false;
        if (!self.holds(x, y, z)) return true;
        return self.isSolid(self.at[self.index(x, y, z)]);
    }

    pub fn corner(self: Cells) V3 {
        return .{ @as(f32, @floatFromInt(self.size[0])) * -0.5, 0, @as(f32, @floatFromInt(self.size[2])) * -0.5 };
    }

    /// Which block a point is in.
    pub fn place(self: Cells, point: V3) [3]i32 {
        const inside = std.math.clamp(point - self.corner(), math.splat(-1e6), math.splat(1e6));
        return @as(@Vector(3, i32), @intFromFloat(@floor(inside)));
    }

    pub fn middle(self: Cells, at: [3]i32) V3 {
        return self.corner() + V3{ @floatFromInt(at[0]), @floatFromInt(at[1]), @floatFromInt(at[2]) } + math.splat(0.5);
    }

    /// Every block between two corners that stops what moves.
    pub fn near(self: Cells, low: V3, high: V3, found: *physics.Near) void {
        if (self.isEmpty()) return;
        const first = self.place(low);
        const last = self.place(high);

        var x = first[0];
        while (x <= last[0]) : (x += 1) {
            var z = first[2];
            while (z <= last[2]) : (z += 1) {
                var y = first[1];
                while (y <= last[1]) : (y += 1) {
                    if (self.wall(x, y, z)) found.addBox(.{ .center = self.middle(.{ x, y, z }), .size = .{ 1, 1, 1 } });
                }
            }
        }
    }

    pub fn distance(self: Cells, from: V3, direction: V3, reach: f32) ?f32 {
        if (self.isEmpty()) return null;
        const hit = self.ray(from, direction, reach) orelse return null;
        return hit.far;
    }

    /// Below the water there are caves, and holes that somebody dug.
    pub fn isDry(self: Cells, point: V3) bool {
        const x, const y, const z = self.place(point);
        return self.holds(x, y, z) and self.get(x, y, z) == 0;
    }

    pub const Hit = struct {
        far: f32,
        at: [3]i32,
        /// The block the ray was in before it.
        before: [3]i32,
    };

    /// The first solid block along a ray: goes from one block to the next.
    pub fn ray(self: Cells, from: V3, direction: V3, reach: f32) ?Hit {
        const start: [3]f32 = from - self.corner();
        const way: [3]f32 = direction;

        // How far along the ray the next border is on each axis, and how far apart borders are.
        var next: [3]f32 = @splat(std.math.inf(f32));
        var between: [3]f32 = @splat(std.math.inf(f32));
        for (0..3) |axis| {
            if (@abs(way[axis]) < 1e-9) continue;
            const inside = start[axis] - @floor(start[axis]);
            const to_border = if (way[axis] > 0) 1 - inside else inside;
            between[axis] = 1 / @abs(way[axis]);
            next[axis] = to_border * between[axis];
        }

        var at = self.place(from);
        var before = at;
        var far: f32 = 0;
        while (far <= reach) {
            if (self.isSolid(self.get(at[0], at[1], at[2]))) return .{ .far = far, .at = at, .before = before };

            const axis: usize = if (next[0] < next[1] and next[0] < next[2]) 0 else if (next[1] < next[2]) 1 else 2;
            before = at;
            far = next[axis];
            next[axis] += between[axis];
            at[axis] += if (way[axis] > 0) 1 else -1;
        }
        return null;
    }

    fn isSolid(self: Cells, kind: u8) bool {
        return kind != 0 and self.kinds[kind].solid();
    }
};
