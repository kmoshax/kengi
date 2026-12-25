//! What games ask thousands of times for every picture. It is a program part of its own, so that it is as quick as it can be also in
//! a game that is compiled in a second while somebody changes it.
const std = @import("std");
const math = @import("math");

/// `walls.zig` has already looked at what it asks, so a mistake in here is said in short.
pub const panic = std.debug.simple_panic;

export fn kengi_noise(x: f32, y: f32, z: f32, octaves: u32) f32 {
    const point: math.V3 = .{ x, y, z };
    return if (octaves == 1) math.noise(point) else math.roughNoise(point, octaves);
}
