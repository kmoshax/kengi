//! Players that nobody controls, to try a game with. They know nothing about it, and press whatever buttons it has.
const std = @import("std");
const math = @import("math");
const Input = @import("input").Input;

/// Walks and turns, the same way every time, and presses each button now and then.
pub fn wander(who: u32, time: f32, button_count: u32) Input {
    const own_time = time + @as(f32, @floatFromInt(who)) * 7.3;
    var input: Input = .{
        .move = .{ @sin(own_time * 0.9) * 0.6, 1 },
        .yaw = own_time * 0.9 + @sin(own_time * 0.7) * 1.5,
        .pitch = @sin(own_time * 0.3) * 0.15,
        .pick = @floatFromInt(who % 9),
    };
    for (0..button_count) |button| {
        const pause = 1.7 + 0.9 * @as(f32, @floatFromInt(button));
        if (@mod(own_time, pause) < 0.15) input.press(@intCast(button));
    }
    return input;
}

/// The same, but always around the middle of the world.
pub fn circle(who: usize, position: math.V3, time: f32, button_count: u32) Input {
    var input = wander(@intCast(who), time, button_count);
    const around = std.math.atan2(position[2], position[0]) + 0.5;
    const goal = math.V3{ @cos(around) * 14, 0, @sin(around) * 14 } - position;

    input.move = .{ @sin(time * 3) * 0.4, 1 };
    input.yaw = std.math.atan2(-goal[0], -goal[2]);
    return input;
}
