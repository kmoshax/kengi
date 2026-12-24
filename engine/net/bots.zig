//! Keys for players that nobody controls.
const std = @import("std");
const math = @import("shared").math;
const Input = @import("shared").memory.Input;

/// Keys for a test player: runs around the middle of the map, looks ahead, jumps and shoots.
pub fn tour(who: usize, at: math.V3, time: f32) Input {
    var input = wander(@intCast(who), time);
    const around = std.math.atan2(at[2], at[0]) + 0.5;
    const goal = math.V3{ @cos(around) * 14, 0, @sin(around) * 14 } - at;
    input.move = .{ @sin(time * 3) * 0.4, 1 };
    input.yaw = std.math.atan2(-goal[0], -goal[2]);
    return input;
}

/// Keys for a player nobody controls: walks, turns, jumps and shoots, the same way every time.
pub fn wander(who: u32, time: f32) Input {
    const t = time + @as(f32, @floatFromInt(who)) * 7.3;
    return .{
        .move = .{ @sin(t * 0.9) * 0.6, 1 },
        .yaw = t * 0.9 + @sin(t * 0.7) * 1.5,
        .pitch = @sin(t * 0.3) * 0.15,
        .jump = @mod(t, 3.1) < 0.1,
        .crouch = @mod(t, 9.7) > 8.5,
        .fire = @mod(t, 1.3) < 0.2,
        .use = @mod(t, 4.1) < 0.1,
        .pick = @floatFromInt(who % 9),
    };
}
