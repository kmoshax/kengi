//! A world of blocks. Every block is one metre. The middle of the world is at x 0 and z 0, and its floor at y 0.
const std = @import("std");
const math = @import("math.zig");
const gpu = @import("gpu.zig");
const Shared = @import("memory.zig").Shared;
const V3 = math.V3;

pub const Cells = struct {
    size: [3]i32 = .{ 0, 0, 0 },
    kinds: [*]const gpu.Kind = undefined,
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
    pub fn wall(c: Cells, x: i32, y: i32, z: i32) bool {
        if (y >= c.size[1]) return false;
        if (!c.holds(x, y, z)) return true;
        const k = c.at[c.index(x, y, z)];
        return k != 0 and c.kinds[k].solid();
    }
    pub fn corner(c: Cells) V3 {
        return .{ @as(f32, @floatFromInt(c.size[0])) * -0.5, 0, @as(f32, @floatFromInt(c.size[2])) * -0.5 };
    }
    /// Which block a point is in.
    pub fn place(c: Cells, p: V3) [3]i32 {
        const q = @floor(std.math.clamp(p - c.corner(), math.splat(-1e6), math.splat(1e6)));
        return .{ @intFromFloat(q[0]), @intFromFloat(q[1]), @intFromFloat(q[2]) };
    }
    pub fn middle(c: Cells, at: [3]i32) V3 {
        return c.corner() + V3{ @floatFromInt(at[0]), @floatFromInt(at[1]), @floatFromInt(at[2]) } + math.splat(0.5);
    }

    pub const Hit = struct {
        far: f32,
        at: [3]i32,
        /// The block the ray was in before it.
        before: [3]i32,
    };
    /// The first solid block along a ray: goes from one block to the next.
    pub fn ray(c: Cells, from: V3, direction: V3, reach: f32) ?Hit {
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
        var far: f32 = 0;
        while (far <= reach) {
            const k = c.get(at[0], at[1], at[2]);
            if (k != 0 and c.kinds[k].solid()) return .{ .far = far, .at = at, .before = before };
            const axis: usize = if (next[0] < next[1] and next[0] < next[2]) 0 else if (next[1] < next[2]) 1 else 2;
            before = at;
            far = next[axis];
            next[axis] += each[axis];
            at[axis] += if (way[axis] > 0) 1 else -1;
        }
        return null;
    }
};
