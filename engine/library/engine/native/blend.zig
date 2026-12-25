//! What is seen between two ticks.
const std = @import("std");
const Input = @import("keys.zig").Input;

const Look = @FieldType(Input, "look");

/// Whoever jumps further than this, such as somebody who starts again elsewhere, does not glide there.
const longest_glide = 3;

/// `part` is 0 at the first and 1 at the second. What cannot glide is as in the second.
pub fn between(before: anytype, after: @TypeOf(before), part: f64) @TypeOf(before) {
    const T = @TypeOf(before);
    if (T == Look) return .{ .yaw = turned(before.yaw, after.yaw, part), .pitch = turned(before.pitch, after.pitch, part) };

    switch (@typeInfo(T)) {
        .float => return before + (after - before) * @as(T, @floatCast(part)),
        .vector => |info| {
            if (@typeInfo(info.child) != .float) return after;
            const way = after - before;
            const is_near = @reduce(.Add, way * way) < longest_glide * longest_glide;
            return if (is_near) before + way * @as(T, @splat(@floatCast(part))) else after;
        },
        .optional => return between(before orelse return after, after orelse return after, part),
        .@"union" => switch (after) {
            inline else => |inside, case| {
                if (std.meta.activeTag(before) != case) return after;
                return @unionInit(T, @tagName(case), between(@field(before, @tagName(case)), inside, part));
            },
        },
        .@"struct" => |info| {
            if (@hasDecl(T, "is_thing")) return after;
            var value = after;
            inline for (info.field_names) |name| @field(value, name) = between(@field(before, name), @field(after, name), part);
            return value;
        },
        else => return after,
    }
}

/// The short way round.
fn turned(before: f64, after: f64, part: f64) f64 {
    const turn = @mod(after - before + std.math.pi, 2 * std.math.pi) - std.math.pi;
    return before + turn * part;
}
