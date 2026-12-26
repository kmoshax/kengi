const std = @import("std");
const math = @import("math");
const bridge = @import("bridge");
const Expression = @import("people").Expression;
const DrawBody = @import("people").DrawBody;
const Shared = bridge.Shared;
const V3 = math.V3;
const splat = math.splat;

/// Puts one of each character in front of the camera, to look at them closely. They stand 1.45 m below the eye.
pub fn lineUp(shared: *Shared, eye: bridge.Camera, pose: []const u8) void {
    const mood = std.meta.stringToEnum(Expression, pose);
    const near: f32 = if (mood != null) 1.1 else 2.9;
    const gap: f32 = if (mood != null) 0.5 else 1.05;
    const forward = math.aim(eye.yaw, 0);
    const right = math.cross(forward, .{ 0, 1, 0 });

    const people = &shared.pieces.people;
    people.body_count = people.model_count;
    for (people.bodies[0..people.model_count], 0..) |*body, i| {
        const aside = (@as(f32, @floatFromInt(i)) - @as(f32, @floatFromInt(people.model_count - 1)) * 0.5) * gap;
        body.* = posed(pose, eye.yaw);
        body.feet = @as(V3, eye.position) + forward * splat(near) + right * splat(aside) - V3{ 0, 1.45, 0 };
        body.key = keyOf(pose, i);
        body.model = @intCast(i);
        if (mood) |expression| body.mood = @backingInt(expression);
        if (std.mem.eql(u8, pose, "hold") or std.mem.eql(u8, pose, "bend")) holdStick(shared, body);
    }
}

/// Nobody goes from one pose to the next, each has people of its own.
fn keyOf(pose: []const u8, number: usize) u32 {
    const of_pose: u16 = @truncate(std.hash.Wyhash.hash(0, pose));
    return 1 << 24 | @as(u32, of_pose) << 8 | @as(u32, @intCast(number));
}

/// Facing the camera, unless the pose is better seen from another side.
fn posed(pose: []const u8, camera_yaw: f32) DrawBody {
    const Pose = enum { back, run, hold, bend, fall, lie };
    var body: DrawBody = .{
        .feet = @splat(0),
        .yaw = camera_yaw + std.math.pi,
        .velocity = @splat(0),
        .pitch = 0,
        .key = 0,
        .model = 0,
    };
    switch (std.meta.stringToEnum(Pose, pose) orelse return body) {
        .back => body.yaw = camera_yaw,
        .run => {
            body.yaw = camera_yaw + 1.9;
            body.velocity = math.aim(body.yaw, 0) * splat(6);
        },
        .hold => {},
        .bend => body.eyes = 0.9,
        .fall => body.grounded = false,
        .lie => body.limp = true,
    }
    return body;
}

fn holdStick(shared: *Shared, body: *DrawBody) void {
    const ahead = math.aim(body.yaw, 0);
    const right = math.cross(ahead, .{ 0, 1, 0 });
    const eyes = if (body.eyes > 0) body.eyes else 1.65;
    const begin = @as(V3, body.feet) + V3{ 0, eyes - 0.24, 0 } + right * splat(0.13);
    body.held = begin;
    body.held_yaw = body.yaw;
    body.right_hand = .{ .is_closed = true, .place = .{ 0, 0, 0.22 }, .thick = 0.05 };
    body.left_hand = .{ .is_closed = true, .place = .{ 0, 0, 0.5 }, .thick = 0.05 };
    shared.box(0, begin + ahead * splat(0.45), .{ 0.04, 0.06, 0.9 }, .{ .yaw = body.yaw }, .{ 0.25, 0.13, 0.06 });
}
