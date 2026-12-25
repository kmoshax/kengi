//! Small forms for what the GPU reads a million times. trees.slang and rays.slang open them again.
const std = @import("std");
const math = @import("math");
const V3 = math.V3;
const splat = math.splat;

/// A direction in two numbers of 16 bits: a sphere folded into a square.
pub fn direction(way: V3) u32 {
    const flat = way / splat(@abs(way[0]) + @abs(way[1]) + @abs(way[2]));
    var x = flat[0];
    var y = flat[2];
    if (flat[1] < 0) {
        x = (1 - @abs(flat[2])) * if (flat[0] < 0) @as(f32, -1) else 1;
        y = (1 - @abs(flat[0])) * if (flat[2] < 0) @as(f32, -1) else 1;
    }
    const wide: u32 = @intFromFloat(@round((x * 0.5 + 0.5) * 65535));
    const high: u32 = @intFromFloat(@round((y * 0.5 + 0.5) * 65535));
    return wide | high << 16;
}

/// Six numbers from 0 to 1 in 5 bits each. Their roots are kept, because the eye sees more in the dark.
pub fn light(from_sides: [6]f32) u32 {
    var packed_light: u32 = 0;
    for (from_sides, 0..) |part, side| {
        const share: u32 = @intFromFloat(@round(@sqrt(@min(part, 1)) * 31));
        packed_light |= share << @intCast(side * 5);
    }
    return packed_light;
}

/// Crowns over a square: from which height on, how many metres of them, and how much light a metre takes away, as a power of e.
pub fn roof(low: f32, high: f32, dense: f32, kind: u32) u32 {
    const from: u32 = @intFromFloat(std.math.clamp((low + 1024) * 16, 0, 65535));
    const metres: u32 = @intFromFloat(std.math.clamp(@round(high * 4), 1, 255));
    const share: u32 = @intFromFloat(std.math.clamp(@round(@sqrt(dense / 2) * 15), 1, 15));
    return from | metres << 16 | share << 24 | kind << 28;
}
