//! Numbers with a direction. Up is +y, and yaw 0 looks along -z.
const std = @import("std");

pub const rotation = @import("rotation.zig");
pub const most_octaves = @import("noise.zig").most_octaves;
pub const noise = @import("noise.zig").noise;
pub const roughNoise = @import("noise.zig").roughNoise;
pub const Square = @import("squares.zig").Square;
pub const Squares = @import("squares.zig").Squares;

pub const V2 = @Vector(2, f32);
pub const V3 = @Vector(3, f32);

/// The same number in every direction.
pub fn splat(v: f32) V3 {
    return @splat(v);
}

pub fn dot(a: anytype, b: @TypeOf(a)) f32 {
    return @reduce(.Add, a * b);
}

pub fn length(v: anytype) f32 {
    return @sqrt(dot(v, v));
}

/// The same direction with length 1. A zero vector stays zero, so callers never divide by nothing.
pub fn normalize(v: anytype) @TypeOf(v) {
    const size = length(v);
    return if (size > 1e-6) v / @as(@TypeOf(v), @splat(size)) else @splat(0);
}

pub fn cross(a: V3, b: V3) V3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

pub fn clamp(v: f32, low: f32, high: f32) f32 {
    return @max(low, @min(high, v));
}

/// Moves `from` toward `to` by at most `step`, without passing it.
pub fn approach(from: anytype, to: @TypeOf(from), step: f32) @TypeOf(from) {
    const way = to - from;
    if (@TypeOf(from) == f32) return if (@abs(way) <= step) to else from + std.math.sign(way) * step;

    const distance = length(way);
    return if (distance <= step) to else from + way * @as(@TypeOf(from), @splat(step / distance));
}

/// Direction a camera looks in. Positive yaw turns left, positive pitch looks up.
pub fn aim(yaw: f32, pitch: f32) V3 {
    return .{ -@sin(yaw) * @cos(pitch), @sin(pitch), -@cos(yaw) * @cos(pitch) };
}
