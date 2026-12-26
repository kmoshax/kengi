//! What a player does, as the game's code gets it.
const std = @import("std");
const core = @import("core");
const input = @import("input");
const work = @import("work.zig");
const written = @import("written.zig");
const Entity = @import("world.zig").Entity;

/// `Input` in input.kf.
pub const Input = handler: {
    const Update = std.meta.Child(std.meta.Child(@FieldType(Entity.Table, "on_update")));
    break :handler @typeInfo(Update).@"fn".param_types[1].?;
};

pub const Keys = input.Keys;
pub const Words = input.Said;

pub fn given(from: input.Input) Input {
    return .{
        .look = .{ .yaw = from.yaw, .pitch = std.math.clamp(from.pitch, -input.steepest, input.steepest), .roll = 0 },
        .leftStick = @as(@Vector(2, f32), from.left_stick),
        .rightStick = @as(@Vector(2, f32), from.right_stick),
        .pointer = @as(@Vector(2, f32), from.pointer),
        .wheel = from.wheel,
        .isBot = from.is_bot,
        .keys = from.keys,
        .words = from.said,
    };
}

pub fn noWords() Words {
    return .{};
}

/// `what` as numbers, so that it can go to the server with the keys.
pub fn worded(what: anytype) Words {
    const T = @TypeOf(what);
    const width = comptime written.widthOf(T);
    if (width > input.most_said) @compileError("a " ++ @typeName(T) ++ " is too much to say at once");
    var words: Words = .{ .meaning = written.meaningOf(T), .count = width };
    var out: written.Writer = .{ .left = words.numbers[0..width] };
    out.write(what);
    return words;
}

/// Whoever sends it may send anything.
pub fn meant(words: Words, or_else: anytype) @TypeOf(or_else) {
    const T = @TypeOf(or_else);
    const meaning = comptime written.meaningOf(T);
    const width = comptime written.widthOf(T);
    if (words.meaning != meaning or words.count != width) return or_else;
    var in: written.Reader = .{ .left = words.all() };
    return in.read(T) catch or_else;
}

pub fn noKeys() Keys {
    return .{};
}

/// The engine is told which keys the game wants to know about, because bots press only those.
pub fn isDown(key: anytype, keys: Keys) bool {
    work.shared.asked_keys.add(keyOf(key));
    return keys.has(keyOf(key));
}

/// What is pressed together with one more.
pub fn down(key: anytype, keys: Keys) Keys {
    var all = keys;
    all.add(keyOf(key));
    return all;
}

/// As it stands on it: `leftShift` is "Left Shift".
pub fn wordOn(key: anytype) core.Text {
    if (key == .zero) return .fixed("0");
    const above_letters = @as(u32, @backingInt(key)) -% @backingInt(@TypeOf(key).one);
    if (above_letters < 9) return .fixed("123456789"[above_letters..][0..1]);
    return switch (key) {
        inline else => |known| .fixed(comptime titleOf(@tagName(known))),
    };
}

fn titleOf(comptime name: []const u8) []const u8 {
    var text: []const u8 = &.{std.ascii.toUpper(name[0])};
    for (name[1..]) |letter| text = text ++ if (std.ascii.isUpper(letter)) &[_]u8{ ' ', letter } else &[_]u8{letter};
    return text;
}

pub fn keyOf(key: anytype) input.Key {
    return switch (key) {
        inline else => |known| comptime @field(input.Key, apart(@tagName(known))),
    };
}

/// `leftMouse` is `left_mouse` in Zig.
fn apart(comptime name: []const u8) []const u8 {
    var text: []const u8 = "";
    for (name) |letter| text = text ++ if (std.ascii.isUpper(letter)) &[_]u8{ '_', std.ascii.toLower(letter) } else &[_]u8{letter};
    return text;
}
