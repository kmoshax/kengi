//! Takes everything small out of a painted picture, because its scan says that better.
const std = @import("std");
const Picture = @import("images").Picture;
const Field = @import("field.zig").Field;
const light_of = @import("colors.zig").light_of;
const allShown = @import("colors.zig").allShown;
const most = @import("level.zig").most;

/// Nothing narrower than `wide` pixels remains, except for the edge between the two things that `second` tells apart: neither takes
/// colour from the other. `seams` stay as they are.
pub fn softened(gpa: std.mem.Allocator, color: Picture, second: ?Field, seams: ?Field, wide: f32) !Picture {
    const out: Picture = try .init(gpa, color.width, color.height);
    errdefer out.free(gpa);
    @memcpy(out.pixels, color.pixels);

    const weights: Field = try .init(gpa, color.width, color.height);
    defer weights.free(gpa);
    const light: Field = try .init(gpa, color.width, color.height);
    defer light.free(gpa);
    const among = try gpa.alloc(bool, color.pixels.len);
    defer gpa.free(among);
    const shown_of = try allShown(gpa);
    defer gpa.free(shown_of);

    for ([_]bool{ false, true }) |is_second| {
        if (is_second and second == null) break;
        for (among, 0..) |*is_among, i| is_among.* = if (second) |shares| (shares.values[i] > 0.5) == is_second else true;
        for (weights.values, among) |*weight, is_among| weight.* = @floatFromInt(@intFromBool(is_among));
        try weights.blur(gpa, wide / 2);

        for (0..3) |part| {
            for (light.values, color.pixels, among) |*value, pixel, is_among| value.* = if (is_among) @floatFromInt(light_of[pixel[part]]) else 0;
            try light.blur(gpa, wide / 2);
            for (out.pixels, light.values, weights.values, among) |*pixel, value, weight, is_among| {
                if (is_among) pixel.*[part] = shown_of[@as(u16, @intFromFloat(std.math.clamp(value / weight, 0, most)))];
            }
        }
    }

    const kept = seams orelse return out;
    for (out.pixels, color.pixels, kept.values) |*pixel, before, share| {
        for (0..3) |part| {
            const soft: f32 = @floatFromInt(pixel.*[part]);
            const sharp: f32 = @floatFromInt(before[part]);
            pixel.*[part] = @intFromFloat(@round(soft + (sharp - soft) * share));
        }
    }
    return out;
}
