//! A square is a sum of 64 waves (an inverse cosine transform). Here they are added up, first along the columns, then along the rows.
const std = @import("std");
const plane = @import("plane.zig");
const side = plane.side;

const Line = @Vector(side, f32);
/// Row by row.
pub const Factors = [side]Line;

/// What each stored number is multiplied with.
pub fn factorsOf(divisors: *const [64]u16) Factors {
    var factors: [64]f32 = undefined;
    for (divisors, order) |divisor, place| factors[place] = @floatFromInt(divisor);
    return @bitCast(factors);
}

const order = @import("pass.zig").order;

/// Writes 8 rows of 8 pixels, which are `across` apart.
pub fn add(square: *const plane.Square, factors: *const Factors, out: []u8, across: usize) void {
    var lines: Factors = undefined;
    for (&lines, factors, 0..) |*line, factor, row| {
        const stored: @Vector(side, i16) = square[row * side ..][0..side].*;
        line.* = @as(Line, @floatFromInt(stored)) * factor;
    }

    lines = turned(alongColumns(turned(alongColumns(lines))));
    for (lines, 0..) |line, row| {
        const middle: Line = @splat(128.5);
        const bright = @min(@max(line + middle, @as(Line, @splat(0))), @as(Line, @splat(255)));
        out[row * across ..][0..side].* = @as(@Vector(side, u8), @intFromFloat(bright));
    }
}

/// Of all pixels of a square, from its first wave.
pub fn average(first: i16, factors: *const Factors) u8 {
    const flat = @as(f32, @floatFromInt(first)) * factors[0][0] / side;
    return @intFromFloat(std.math.clamp(flat + 128.5, 0, 255));
}

/// Half the height of a wave that is so many sixteenths of a half turn on.
fn wave(comptime sixteenths: comptime_int) Line {
    return @splat(@cos(std.math.pi * @as(comptime_float, sixteenths) / 16.0) / 2.0);
}

/// Even waves are the same from both ends, and odd ones the opposite, so each half is worked out once.
fn alongColumns(from: Factors) Factors {
    const flat = (from[0] + from[4]) * wave(4);
    const split = (from[0] - from[4]) * wave(4);
    const outer = from[2] * wave(2) + from[6] * wave(6);
    const inner = from[2] * wave(6) - from[6] * wave(2);
    const even = [4]Line{ flat + outer, split + inner, split - inner, flat - outer };

    const odd = [4]Line{
        from[1] * wave(1) + from[3] * wave(3) + from[5] * wave(5) + from[7] * wave(7),
        from[1] * wave(3) - from[3] * wave(7) - from[5] * wave(1) - from[7] * wave(5),
        from[1] * wave(5) - from[3] * wave(1) + from[5] * wave(7) + from[7] * wave(3),
        from[1] * wave(7) - from[3] * wave(5) + from[5] * wave(3) - from[7] * wave(1),
    };
    return .{
        even[0] + odd[0], even[1] + odd[1], even[2] + odd[2], even[3] + odd[3],
        even[3] - odd[3], even[2] - odd[2], even[1] - odd[1], even[0] - odd[0],
    };
}

/// Rows become columns.
fn turned(from: Factors) Factors {
    const numbers: [side][side]f32 = @bitCast(from);
    var out: [side][side]f32 = undefined;
    for (numbers, 0..) |row, y| for (row, 0..) |value, x| {
        out[x][y] = value;
    };
    return @bitCast(out);
}
