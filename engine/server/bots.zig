//! Players that nobody controls, to try a game with. They know nothing about it: they move the mouse and the sticks, and press whatever
//! keys it asks about.
const std = @import("std");
const input = @import("input");
const Input = input.Input;

/// Walks and turns, the same way every time, and presses each of the `keys` now and then.
pub fn wander(who: u32, time: f32, keys: input.Keys) Input {
    const own_time = time + @as(f32, @floatFromInt(who)) * 7.3;
    var hands: Input = .{
        .yaw = own_time * 0.9 + @sin(own_time * 0.7) * 1.5,
        .pitch = @sin(own_time * 0.3) * 0.15,
        .left_stick = .{ @sin(own_time * 0.9) * 0.6, 1 },
        .right_stick = .{ @sin(own_time * 0.8), @cos(own_time * 0.6) },
        .pointer = .{ @sin(own_time * 0.5) * 1.2, @sin(own_time * 0.7) * 0.7 },
        .wheel = if (@mod(own_time, 2) < 1.0 / 60.0) -1 else 0,
        .is_bot = true,
    };
    var pause: f32 = 1.7;
    for (std.enums.values(input.Key)) |key| {
        if (!keys.has(key) or opensMenus(key)) continue;
        if (@mod(own_time, pause) < 0.15) hands.keys.add(key);
        pause += 0.9;
    }
    return hands;
}

/// Whoever has a menu before them stands still, and a match is not tried by that.
fn opensMenus(key: input.Key) bool {
    return key == .escape or key == .pad_start;
}

/// The same for somebody who plays over a real connection, in wider circles. It never asks what they see, because that depends on how
/// long the pictures took, and then no match would be like the one before.
pub fn stroll(who: usize, time: f32, keys: input.Keys) Input {
    var hands = wander(@intCast(who), time, keys);
    const way = time + @as(f32, @floatFromInt(who)) * 9.1;
    hands.is_bot = false;
    hands.yaw = way * 0.35 + @sin(way * 0.8) * 1.2;
    hands.left_stick = .{ @sin(time * 3) * 0.4, 1 };
    return hands;
}
