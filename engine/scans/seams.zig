//! Finds what is narrow and dark in a painted picture, such as the gaps between planks and stones.
const std = @import("std");
const Picture = @import("images").Picture;
const Field = @import("field.zig").Field;

/// 1 in the middle of a gap, and 0 where there is none. Nothing wider than `wide` pixels counts: it is a shadow or another thing
/// (Meyer 1979, the black top hat).
pub fn seamsOf(gpa: std.mem.Allocator, color: Picture, wide: f32) !Field {
    const light: Field = try .init(gpa, color.width, color.height);
    errdefer light.free(gpa);
    for (light.values, color.pixels) |*value, pixel| value.* = lightOf(pixel);
    try light.blur(gpa, 0.6);

    const without: Field = try .init(gpa, color.width, color.height);
    defer without.free(gpa);
    @memcpy(without.values, light.values);
    const reach: usize = @intFromFloat(@ceil(wide / 2));
    try without.spread(gpa, reach, .highest);
    try without.spread(gpa, reach, .lowest);

    for (light.values, without.values) |*value, around| {
        // Grain and dirt are a little darker too.
        const slightly_dark = 0.08;
        const clearly_dark = 0.22;
        const share = std.math.clamp((around - value.* - slightly_dark) / (clearly_dark - slightly_dark), 0, 1);
        value.* = share * share * (3 - 2 * share);
    }
    try withoutSpots(gpa, light, wide);
    return light;
}

/// Gaps are long and hang together. What stands alone is a spot in the stone.
fn withoutSpots(gpa: std.mem.Allocator, seams: Field, wide: f32) !void {
    const is_seam: Field = try .init(gpa, seams.width, seams.height);
    defer is_seam.free(gpa);
    for (is_seam.values, seams.values) |*is, share| is.* = if (share > 0.2) 1 else 0;
    try is_seam.withoutIslands(gpa, 1, @intFromFloat(wide * wide));

    // The soft edges of a gap stay with it.
    try is_seam.spread(gpa, 1, .highest);
    for (seams.values, is_seam.values) |*share, is| share.* *= is;
}

/// From 0 to 1, in steps that look equal.
fn lightOf(pixel: [4]u8) f32 {
    const weights = [3]f32{ 0.2126, 0.7152, 0.0722 };
    var sum: f32 = 0;
    for (weights, pixel[0..3]) |weight, part| sum += weight * bright[part];
    return std.math.cbrt(sum);
}

/// How much light each number of a screen is.
const bright: [256]f32 = made: {
    @setEvalBranchQuota(100_000);
    var table: [256]f32 = undefined;
    for (&table, 0..) |*light, shown| light.* = std.math.pow(f32, @as(f32, shown) / 255, 2.2);
    break :made table;
};
