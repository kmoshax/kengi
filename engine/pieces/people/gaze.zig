//! Where somebody looks. Eyes never glide: they jump, rest for a moment and jump again. The head follows later, and only part of the way.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Body = @import("body.zig").Body;
const DrawBody = @import("share.zig").DrawBody;
const rotation = math.rotation;
const V3 = math.V3;
const splat = math.splat;

/// Radians to the left and up.
pub const Angles = @Vector(2, f32);

/// What somebody can look at.
pub const Sight = struct {
    who: u32,
    at: V3,
    /// How much it draws eyes: 1 for somebody who only stands there.
    pull: f32,
};

/// What changes a face from outside.
pub const Around = struct {
    sights: []const Sight,
    /// Toward the sun or the moon, and how high the sun is, from -1 to 1.
    light: V3,
    day: f32,
};

const farthest = 14;
/// Nobody turns around for something behind them.
const widest: Angles = .{ 1.25, 0.8 };
/// How far eyes turn in the head, and the head on the neck.
const eyes_reach: Angles = .{ 0.6, 0.45 };
const head_reach: Angles = .{ 0.7, 0.35 };
/// In radians for each second.
const eyes_speed = 9;
/// A look into the distance is as good as somebody this interesting.
const distance_pull = 0.45;

pub const Gaze = struct {
    /// Whom it looks at. Nothing is a look into the distance.
    who: ?u32 = null,
    /// Where in the distance.
    away: [2]f32 = @splat(0),
    /// Eyes look at one side of a face and then at the other.
    beside: [2]f32 = @splat(0),
    next_choice: f32 = 0,
    next_jump: f32 = 0,
    random: std.Random.DefaultPrng,

    eyes: [2]f32 = @splat(0),
    head: [2]f32 = @splat(0),
    /// How far the eyes just jumped.
    jumped: f32 = 0,
    /// The light that reaches the face, from 0 to 1.
    dazzled: f32 = 0.4,

    pub fn init(key: u32) Gaze {
        return .{ .random = .init(key) };
    }

    pub fn step(self: *Gaze, body: *const Body, look: DrawBody, around: Around, world: anytype, dt: f32) void {
        if (body.clock >= self.next_choice) self.choose(body, look, around, world);
        if (body.clock >= self.next_jump) self.jump(body.clock);

        const goal = self.goalOf(body, look, around.sights);
        const free_neck = 1 - 0.85 * body.gait.holdingWithBoth();
        const head_goal = limited(goal * @as(Angles, @splat(0.6 * free_neck)), head_reach);
        const head = @as(Angles, self.head) + (head_goal - @as(Angles, self.head)) * @as(Angles, @splat(1 - @exp(-dt * 5)));
        self.head = head;

        // While the head turns, the eyes turn back and stay with what they look at.
        const eyes_goal = limited(goal - head, eyes_reach) + @as(Angles, self.beside);
        const from: Angles = self.eyes;
        self.eyes = math.approach(from, eyes_goal, eyes_speed * dt);
        self.jumped = math.length(eyes_goal - from);
    }

    /// From straight ahead to what it looks at.
    fn goalOf(self: *Gaze, body: *const Body, look: DrawBody, sights: []const Sight) Angles {
        if (self.who) |who| for (sights) |sight| {
            if (sight.who == who) return limited(anglesTo(body, look, sight.at), widest);
        };
        return self.away;
    }

    fn jump(self: *Gaze, clock: f32) void {
        const random = self.random.random();
        self.next_jump = clock + 0.25 + 0.9 * random.float(f32);
        self.beside = .{ (random.float(f32) - 0.5) * 0.11, (random.float(f32) - 0.6) * 0.07 };
    }

    /// Something else, and for how long.
    fn choose(self: *Gaze, body: *const Body, look: DrawBody, around: Around, world: anytype) void {
        const random = self.random.random();
        const eyes = body.eyes();
        self.who = null;
        self.away = .{ (random.float(f32) - 0.5) * 0.7, (random.float(f32) - 0.5) * 0.12 };
        self.next_choice = body.clock + 0.7 + 1.6 * random.float(f32);
        self.dazzled = lightOn(body, around, world);

        var best = distance_pull * (1 + body.gait.holdingWithBoth()) * random.float(f32);
        for (around.sights) |sight| {
            if (sight.who == look.key) continue;
            const far = math.length(sight.at - eyes);
            const angles = anglesTo(body, look, sight.at);
            const is_seen = far < farthest and far > 0.1 and @reduce(.And, @abs(angles) < widest);
            if (!is_seen) continue;

            const in_front = 1 - 0.5 * @abs(angles[0]) / widest[0];
            const worth = sight.pull * in_front / (1 + far / 4) * (0.6 + 0.4 * random.float(f32));
            if (worth <= best or !isFree(world, eyes, sight.at)) continue;
            best = worth;
            self.who = sight.who;
            self.next_choice = body.clock + 1.2 + 2.2 * random.float(f32);
        }
    }

    fn anglesTo(body: *const Body, look: DrawBody, at: V3) Angles {
        const to = rotation.turn(rotation.ry(-body.yaw), at - body.eyes());
        const height = std.math.atan2(to[1], @sqrt(to[0] * to[0] + to[2] * to[2]));
        return .{ std.math.atan2(-to[0], -to[2]), height - look.pitch * 0.9 };
    }

    fn isFree(world: anytype, from: V3, to: V3) bool {
        const skin = 0.3;
        const far = math.length(to - from);
        return far < skin or physics.ray(world, from, math.normalize(to - from), far) > far - skin;
    }

    /// The sky from above, and the sun in the face.
    fn lightOn(body: *const Body, around: Around, world: anytype) f32 {
        const outside = 40;
        const eyes = body.eyes();
        const by_day = math.clamp(around.day * 4, 0, 1);
        const open: f32 = if (physics.ray(world, eyes, .{ 0, 1, 0 }, outside) >= outside) 1 else 0;
        const facing = math.clamp(math.dot(math.aim(body.yaw, 0), around.light) * 1.6, 0, 1);
        const sun: f32 = if (facing > 0 and physics.ray(world, eyes, around.light, outside) >= outside) facing else 0;
        return by_day * (0.15 + 0.35 * open + 0.5 * sun);
    }

    fn limited(angles: Angles, reach: Angles) Angles {
        return @max(-reach, @min(reach, angles));
    }
};
