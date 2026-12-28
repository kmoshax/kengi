//! What is seen between two ticks.
const std = @import("std");
const rotation = @import("math").rotation;
const Input = @import("keys.zig").Input;

const Look = @FieldType(Input, "look");

/// In metres a second. Whoever would have to be faster has started again elsewhere, and does not glide there.
const fastest = 180;

/// In metres. A guess that was further off than this does not fade away.
const longest_drift = 3;

/// A moment between two states.
pub const Between = struct {
    /// 0 at the first and 1 at the second.
    part: f64,
    clock: f64,
    /// How long after the first the second is.
    seconds: f64,
};

/// What cannot glide stays as in the first until the second is reached.
pub fn between(before: anytype, after: @TypeOf(before), moment: Between) @TypeOf(before) {
    const T = @TypeOf(before);
    const part = moment.part;
    const clock = moment.clock;
    const reached = if (part < 1) before else after;
    if (comptime isNamed(T, "Timer")) return reached;
    if (comptime isNamed(T, "Moment")) return if (after.began <= clock) after else before;
    if (T == Look) return lookBetween(before, after, part);

    switch (@typeInfo(T)) {
        .float => return before + (after - before) * @as(T, @floatCast(part)),
        .vector => |info| {
            if (@typeInfo(info.child) != .float) return reached;
            const way = after - before;
            const longest: @TypeOf(way[0]) = @floatCast(fastest * moment.seconds);
            const is_near = @reduce(.Add, way * way) < longest * longest;
            return if (is_near) before + way * @as(T, @splat(@floatCast(part))) else reached;
        },
        .array => {
            var value = after;
            for (&value, before) |*item, earlier| item.* = between(earlier, item.*, moment);
            return value;
        },
        .optional => |info| {
            const later = after orelse return reached;
            if (comptime isNamed(info.child, "Moment")) return if (later.began <= clock) after else before;
            return between(before orelse return reached, later, moment);
        },
        .@"union" => switch (after) {
            inline else => |inside, case| {
                if (std.meta.activeTag(before) != case) return reached;
                return @unionInit(T, @tagName(case), between(@field(before, @tagName(case)), inside, moment));
            },
        },
        .@"struct" => |info| {
            if (@hasDecl(T, "is_thing")) return reached;
            var value = after;
            inline for (info.field_names) |name| @field(value, name) = between(@field(before, name), @field(after, name), moment);
            return value;
        },
        else => return reached,
    }
}

/// `value`, and a part of the way from `right` to `wrong` added to it. Only places, speeds and the like are moved.
pub fn shifted(value: anytype, right: @TypeOf(value), wrong: @TypeOf(value), part: f64) @TypeOf(value) {
    const T = @TypeOf(value);
    if (comptime isNamed(T, "Timer") or isNamed(T, "Moment")) return value;
    if (T == Look) return lookShifted(value, right, wrong, part);

    switch (@typeInfo(T)) {
        .array => {
            var result = value;
            for (&result, right, wrong) |*item, from, to| item.* = shifted(item.*, from, to, part);
            return result;
        },
        .float => return value + (wrong - right) * @as(T, @floatCast(part)),
        .vector => |info| {
            if (@typeInfo(info.child) != .float) return value;
            const way = wrong - right;
            const is_near = @reduce(.Add, way * way) < longest_drift * longest_drift;
            return if (is_near) value + way * @as(T, @splat(@floatCast(part))) else value;
        },
        .optional => return shifted(value orelse return null, right orelse return value, wrong orelse return value, part),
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

/// Whether it is this struct of our own library, of whatever it may be, as in `Moment<Shot>`.
pub fn isNamed(comptime T: type, comptime name: []const u8) bool {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "kaf_name")) return false;
    return std.mem.eql(u8, T.kaf_name, name) or std.mem.startsWith(u8, T.kaf_name, name ++ "<");
}

/// Whoever only looks around keeps the head upright on the way. What tumbles turns around any axis.
fn lookBetween(before: Look, after: Look, part: f64) Look {
    const is_upright = before.roll == 0 and after.roll == 0;
    if (is_upright) return .{ .yaw = turned(before.yaw, after.yaw, part), .pitch = turned(before.pitch, after.pitch, part), .roll = 0 };

    const way = rotation.mix(rotation.ofAngles(anglesOf(before)), rotation.ofAngles(anglesOf(after)), @floatCast(part));
    const angles = rotation.toAngles(way);
    return .{ .yaw = angles.yaw, .pitch = angles.pitch, .roll = angles.roll };
}

/// Where somebody looks is their own affair and never wrong. Only what tumbles is turned.
fn lookShifted(value: Look, right: Look, wrong: Look, part: f64) Look {
    const is_upright = right.roll == 0 and wrong.roll == 0;
    if (is_upright) return value;

    const turn = rotation.mul(rotation.ofAngles(anglesOf(wrong)), rotation.back(rotation.ofAngles(anglesOf(right))));
    const angles = rotation.toAngles(rotation.mul(rotation.mix(rotation.none, turn, @floatCast(part)), rotation.ofAngles(anglesOf(value))));
    return .{ .yaw = angles.yaw, .pitch = angles.pitch, .roll = angles.roll };
}

/// A `Look` with half as many digits.
pub fn anglesOf(look: anytype) rotation.Angles {
    return .{ .yaw = @floatCast(look.yaw), .pitch = @floatCast(look.pitch), .roll = @floatCast(look.roll) };
}

/// The short way round.
fn turned(before: f64, after: f64, part: f64) f64 {
    const turn = @mod(after - before + std.math.pi, 2 * std.math.pi) - std.math.pi;
    return before + turn * part;
}
