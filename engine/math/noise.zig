const std = @import("std");
const math = @import("math.zig");
const V3 = math.V3;
const Cell = @Vector(3, i32);

/// Smooth random hills from 0 to 1, always the same for the same point. One hill is about one unit wide.
pub fn noise(point: V3) f32 {
    const low = @floor(point);
    const inside = point - low;
    const smooth = inside * inside * (math.splat(3) - math.splat(2) * inside);

    const cell: Cell = @intFromFloat(low);
    var sum: f32 = 0;
    inline for (0..8) |corner| {
        const offset: Cell = .{ corner & 1, corner >> 1 & 1, corner >> 2 };
        const near = @select(f32, offset == @as(Cell, @splat(1)), smooth, math.splat(1) - smooth);
        sum += @reduce(.Mul, near) * random(cell + offset);
    }
    return sum;
}

fn random(cell: Cell) f32 {
    var hash: u32 = @bitCast(cell[0] *% 374761393 +% cell[1] *% 668265263 +% cell[2] *% 1274126177);
    hash = (hash ^ hash >> 13) *% 1103515245;
    hash ^= hash >> 16;
    return @as(f32, @floatFromInt(hash & 0xffffff)) / 0xffffff;
}
