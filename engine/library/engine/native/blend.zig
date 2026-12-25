//! What is seen between two ticks.
const std = @import("std");
const Input = @import("keys.zig").Input;

const Look = @FieldType(Input, "look");

/// Whoever jumps further than this, such as somebody who starts again elsewhere, does not glide there.
const longest_glide = 3;

/// `part` is 0 at the first and 1 at the second. What cannot glide stays as in the first until the second is reached. `clock` says
/// when that is.
pub fn between(before: anytype, after: @TypeOf(before), part: f64, clock: f64) @TypeOf(before) {
    const T = @TypeOf(before);
    const reached = if (part < 1) before else after;
    if (comptime isNamed(T, "Timer")) return reached;
    if (comptime isNamed(T, "Moment")) return if (after.began <= clock) after else before;
    if (T == Look) return .{ .yaw = turned(before.yaw, after.yaw, part), .pitch = turned(before.pitch, after.pitch, part) };

    switch (@typeInfo(T)) {
        .float => return before + (after - before) * @as(T, @floatCast(part)),
        .vector => |info| {
            if (@typeInfo(info.child) != .float) return reached;
            const way = after - before;
            const is_near = @reduce(.Add, way * way) < longest_glide * longest_glide;
            return if (is_near) before + way * @as(T, @splat(@floatCast(part))) else reached;
        },
        .optional => |info| {
            const later = after orelse return reached;
            if (comptime isNamed(info.child, "Moment")) return if (later.began <= clock) after else before;
            return between(before orelse return reached, later, part, clock);
        },
        .@"union" => switch (after) {
            inline else => |inside, case| {
                if (std.meta.activeTag(before) != case) return reached;
                return @unionInit(T, @tagName(case), between(@field(before, @tagName(case)), inside, part, clock));
            },
        },
        .@"struct" => |info| {
            if (@hasDecl(T, "is_thing")) return reached;
            var value = after;
            inline for (info.field_names) |name| @field(value, name) = between(@field(before, name), @field(after, name), part, clock);
            return value;
        },
        else => return reached,
    }
}

/// `value`, and a part of the way from `right` to `wrong` added to it. Only places, speeds and the like are moved.
pub fn shifted(value: anytype, right: @TypeOf(value), wrong: @TypeOf(value), part: f64) @TypeOf(value) {
    const T = @TypeOf(value);
    if (comptime isNamed(T, "Timer") or isNamed(T, "Moment")) return value;
    if (T == Look) return value;

    switch (@typeInfo(T)) {
        .float => return value + (wrong - right) * @as(T, @floatCast(part)),
        .vector => |info| {
            if (@typeInfo(info.child) != .float) return value;
            const way = wrong - right;
            const is_near = @reduce(.Add, way * way) < longest_glide * longest_glide;
            return if (is_near) value + way * @as(T, @splat(@floatCast(part))) else value;
        },
        .@"struct" => |info| {
            if (@hasDecl(T, "is_thing")) return value;
            var result = value;
            inline for (info.field_names) |name| {
                @field(result, name) = shifted(@field(value, name), @field(right, name), @field(wrong, name), part);
            }
            return result;
        },
        else => return value,
    }
}

/// Whether it is this struct of our own library.
fn isNamed(comptime T: type, comptime name: []const u8) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "kaf_name") and std.mem.eql(u8, T.kaf_name, name);
}

/// The short way round.
fn turned(before: f64, after: f64, part: f64) f64 {
    const turn = @mod(after - before + std.math.pi, 2 * std.math.pi) - std.math.pi;
    return before + turn * part;
}
