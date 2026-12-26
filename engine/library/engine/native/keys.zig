//! What a player does, as the game's code gets it.
const std = @import("std");
const input = @import("input");
const work = @import("work.zig");
const Entity = @import("world.zig").Entity;

/// `Input` in input.kf.
pub const Input = handler: {
    const Update = std.meta.Child(std.meta.Child(@FieldType(Entity.Table, "on_update")));
    break :handler @typeInfo(Update).@"fn".param_types[1].?;
};

/// Nobody can look further up or down than that.
const steepest = 1.5;

pub fn given(from: input.Input) Input {
    return .{
        .look = .{ .yaw = from.yaw, .pitch = std.math.clamp(from.pitch, -steepest, steepest), .roll = 0 },
        .move = @as(@Vector(2, f32), from.move),
        .pick = from.pick,
        .isBot = from.is_bot,
        .keys = @bitCast(from.keys),
    };
}

/// The engine is told which keys the game wants to know about, because bots press only those.
pub fn isDown(key: anytype, keys: i64) bool {
    const bit = bitOf(key);
    work.shared.asked_keys |= bit;
    return @as(u64, @bitCast(keys)) & bit != 0;
}

fn bitOf(key: anytype) u64 {
    return switch (key) {
        inline else => |known| comptime input.bitOf(@field(input.Key, apart(@tagName(known)))),
    };
}

/// What is pressed together with one more.
pub fn down(key: anytype, keys: i64) i64 {
    return @bitCast(@as(u64, @bitCast(keys)) | bitOf(key));
}

/// `leftMouse` is `left_mouse` in Zig.
fn apart(comptime name: []const u8) []const u8 {
    var text: []const u8 = "";
    for (name) |letter| text = text ++ if (std.ascii.isUpper(letter)) &[_]u8{ '_', std.ascii.toLower(letter) } else &[_]u8{letter};
    return text;
}
