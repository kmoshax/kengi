//! Small forms for what the GPU reads a million times. trees.slang opens them again.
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
