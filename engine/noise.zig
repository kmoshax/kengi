//! Uneven patches in several sizes, repeated every 64 units. All materials are made from this one picture.
const std = @import("std");

pub const size = 1024;
/// Every smaller size of the picture, one after the other.
pub const bytes = size * size * 4 / 3 + 16;

pub const Made = struct { levels: u32, bytes: u32 };

/// Fills `out` with the picture in full size, then half, and so on.
pub fn make(gpa: std.mem.Allocator, out: []u8) !Made {
    const cell = 16;
    const sum = try gpa.alloc(f32, size * size);
    defer gpa.free(sum);
    @memset(sum, 0);
    var random = std.Random.DefaultPrng.init(7);
    // 1, 2 and 4 patches to a unit, each weaker than the one before. The shader adds two finer ones the same way.
    for (0..3) |i| {
        const step = @as(usize, cell) >> @intCast(i);
        const n = size / step;
        const points = try gpa.alloc(f32, n * n);
        defer gpa.free(points);
        for (points) |*p| p.* = random.random().float(f32);
        const weight = ([3]f32{ 0.5, 0.3, 0.2 })[i];
        for (0..size) |y| for (0..size) |x| {
            const fx = @as(f32, @floatFromInt(x % step)) / @as(f32, @floatFromInt(step));
            const fy = @as(f32, @floatFromInt(y % step)) / @as(f32, @floatFromInt(step));
            const sx = fx * fx * (3 - 2 * fx);
            const sy = fy * fy * (3 - 2 * fy);
            const x0 = x / step;
            const y0 = y / step;
            const x1 = (x0 + 1) % n;
            const y1 = (y0 + 1) % n;
            const a = points[y0 * n + x0] * (1 - sx) + points[y0 * n + x1] * sx;
            const b = points[y1 * n + x0] * (1 - sx) + points[y1 * n + x1] * sx;
            sum[y * size + x] += weight * (a * (1 - sy) + b * sy);
        };
    }
    var at: usize = 0;
    var wide: usize = size;
    var levels: u32 = 0;
    while (true) {
        for (sum[0 .. wide * wide], out[at..][0 .. wide * wide]) |v, *o| o.* = @intFromFloat(std.math.clamp(v, 0, 1) * 255);
        at += wide * wide;
        levels += 1;
        if (wide == 4) break;
        // The next size is written over the front of this one. It is always behind what is still to be read.
        const half = wide / 2;
        for (0..half) |y| for (0..half) |x| {
            const o = y * 2 * wide + x * 2;
            sum[y * half + x] = (sum[o] + sum[o + 1] + sum[o + wide] + sum[o + wide + 1]) * 0.25;
        };
        wide = half;
    }
    return .{ .levels = levels, .bytes = @intCast(at) };
}
