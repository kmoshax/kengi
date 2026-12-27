const math = @import("math");
const shaders = @import("shaders");
const layout = @import("shapes").layout;
const Shown = @import("shapes").Shown;
const Ball = @import("drawing").Ball;
const Portion = @import("shelf.zig").Portion;
const V3 = math.V3;

pub fn poseOf(shown: Shown) layout.Pose {
    return .{ .at = shown.at, .turned = math.rotation.ofAngles(.{ .yaw = shown.yaw, .pitch = shown.pitch, .roll = shown.roll }) };
}

pub fn ballOf(portion: Portion, pose: layout.Pose) Ball {
    return .{ .middle = @as(V3, pose.at) + math.rotation.turn(pose.turned, portion.ball.middle), .radius = portion.ball.radius };
}

/// What is drawn of one portion. `place` is that of the shape among all that the shaders know.
pub fn thingOf(shown: Shown, place: usize, portion: Portion, ball: Ball) shaders.Thing {
    return .{
        .middle = ball.middle,
        .radius = ball.radius,
        .finest = shown.finest,
        .coarsest = @min(shown.coarsest, 2 * portion.ball.radius),
        .first = portion.first,
        .count = portion.count,
        .number = @as(u32, @intCast(place)) << layout.material_bits | portion.material,
    };
}
