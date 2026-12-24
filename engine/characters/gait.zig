//! How a body stands, walks, falls, and holds something. No recorded animation: every angle is worked out from the speed.
const std = @import("std");
const math = @import("math");
const DrawBody = @import("bridge").DrawBody;
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const mul = rotation.mul;
const mix = rotation.mix;
const back = rotation.back;
const rx = rotation.rx;
const ry = rotation.ry;
const rz = rotation.rz;
const splat = math.splat;

const half_turn = std.math.pi / 2.0;

const Side = struct {
    /// 1 on the left and -1 on the right.
    sign: f32,
    /// Where in the cycle of two steps this leg is ahead of the left one.
    ahead: f32,
    upper_leg: Bone,
    lower_leg: Bone,
    foot: Bone,
    upper_arm: Bone,
    lower_arm: Bone,
    hand: Bone,
    first_finger: Bone,
};
const left: Side = .{
    .sign = 1,
    .ahead = 0,
    .upper_leg = .leftUpperLeg,
    .lower_leg = .leftLowerLeg,
    .foot = .leftFoot,
    .upper_arm = .leftUpperArm,
    .lower_arm = .leftLowerArm,
    .hand = .leftHand,
    .first_finger = .leftThumbMetacarpal,
};
const right: Side = .{
    .sign = -1,
    .ahead = std.math.pi,
    .upper_leg = .rightUpperLeg,
    .lower_leg = .rightLowerLeg,
    .foot = .rightFoot,
    .upper_arm = .rightUpperArm,
    .lower_arm = .rightLowerArm,
    .hand = .rightHand,
    .first_finger = .rightThumbMetacarpal,
};

/// Everything here follows what the game says a little later, so that nothing snaps.
pub const Gait = struct {
    velocity: V3 = @splat(0),
    /// How far through two steps, from 0 to 1.
    stride: f32 = 0,
    bent: f32 = 0,
    airborne: f32 = 0,
    lying: f32 = 0,
    holding: f32 = 0,
    /// Seen from the feet. It is kept while the hands let go.
    bar: Bar = .{},

    const Bar = struct { begin: V3 = @splat(0), right_hand: f32 = 0, left_hand: f32 = 0 };

    pub fn walk(self: *Gait, body: *Body, look: DrawBody, dt: f32) void {
        self.approach(look, dt);
        const step = self.nextStep(body, dt);

        for ([_]Side{ left, right }) |side| {
            moveLeg(body, side, step);
            self.moveArm(body, side, step);
            curlFingers(body, side, 0.35 + 0.65 * self.holding);
        }
        self.moveBack(body, look, step);
        self.moveHips(body, step);
    }

    fn approach(self: *Gait, look: DrawBody, dt: f32) void {
        const facing = ry(-look.yaw);
        const soon = 1 - @exp(-dt * 12);
        self.velocity += (rotation.turn(facing, look.velocity) - self.velocity) * splat(soon);
        self.bent += (look.bent - self.bent) * soon;
        self.airborne += (asNumber(!look.grounded) - self.airborne) * soon;
        self.lying += (look.lying - self.lying) * (1 - @exp(-dt * 7));
        self.holding += (asNumber(look.holds_bar) - self.holding) * (1 - @exp(-dt * 10));
        if (look.holds_bar) self.bar = .{
            .begin = rotation.turn(facing, @as(V3, look.bar) - @as(V3, look.feet)),
            .right_hand = look.right_hand,
            .left_hand = look.left_hand,
        };
    }

    /// What all limbs share in this picture.
    const Step = struct {
        phase: f32,
        /// 0 when standing, 1 when walking.
        amount: f32,
        /// 0 when walking, 1 when running.
        run: f32,
        forward: f32,
        aside: f32,
        squat: f32,
        breath: f32,
    };

    fn nextStep(self: *Gait, body: *const Body, dt: f32) Step {
        const flat = V3{ self.velocity[0], 0, self.velocity[2] };
        const speed = math.length(flat);
        const run = math.clamp((speed - 2.5) / 3.5, 0, 1);
        const moving = speed > 0.1;

        // Longer legs and faster runs take longer steps.
        const cycle = body.model.legs * body.model.scale * (1.7 + 1.5 * run);
        self.stride = @mod(self.stride + speed * dt / cycle, 1);

        return .{
            .phase = self.stride * 2 * std.math.pi,
            .amount = @min(1, speed / 1.2) * (1 - self.airborne) * (1 - self.lying),
            .run = run,
            .forward = if (moving) -flat[2] / speed else 0,
            .aside = if (moving) flat[0] / speed else 0,
            .squat = self.bent * 0.95 + self.airborne * 0.35,
            .breath = @sin(body.clock * 1.7),
        };
    }

    fn moveLeg(body: *Body, side: Side, step: Step) void {
        const phase = step.phase + side.ahead;
        const swing = @sin(phase) * (0.42 + 0.38 * step.run) * step.amount;
        // The knee bends while the leg comes forward.
        const lift = @max(0, @cos(phase)) * (0.55 + 0.75 * step.run) * step.amount;
        const thigh = swing * step.forward + step.squat + step.run * 0.12 * step.amount + lift * 0.35;
        const knee = step.squat * 2 + lift + 0.06 + step.run * 0.2 * step.amount;
        const toes = @max(0, -@sin(phase)) * 0.35 * step.amount;

        body.turnBone(side.upper_leg, mul(rz(-swing * step.aside + side.sign * 0.03), rx(thigh)));
        body.turnBone(side.lower_leg, rx(-knee));
        body.turnBone(side.foot, rx(knee - thigh - toes));
    }

    fn moveArm(self: *const Gait, body: *Body, side: Side, step: Step) void {
        // An arm swings against its leg.
        const swing = -@sin(step.phase + side.ahead) * (0.35 + 0.35 * step.run) * step.amount * step.forward;
        const down = 1.22 - 0.10 * step.run - 0.5 * self.airborne;
        const loose = mul(rx(swing), rz(side.sign * (down + step.breath * 0.01)));
        const loose_bend = 0.25 + 0.95 * step.run * step.amount + 0.3 * self.airborne;

        const is_right = side.sign < 0;
        const held = if (is_right) mul(rx(0.55), rz(-0.95)) else mul(mul(ry(-0.45), rx(1.05)), rz(1.05));
        const held_bend: f32 = if (is_right) 1.75 else 0.75;

        body.turnBone(side.upper_arm, mix(loose, held, self.holding));
        body.turnBone(side.lower_arm, ry(-side.sign * std.math.lerp(loose_bend, held_bend, self.holding)));
        body.turnBone(side.hand, rotation.none);
    }

    fn moveBack(self: *const Gait, body: *Body, look: DrawBody, step: Step) void {
        const pitch = math.clamp(look.pitch, -1.2, 1.2) * (1 - self.lying);
        const lean = 0.05 * step.amount + 0.16 * step.run * step.amount * step.forward + 0.30 * self.bent;
        const twist = ry(@sin(step.phase) * 0.10 * step.amount);
        const drift = @sin(body.clock * 0.6) * 0.015;

        body.turnBone(.spine, mul(twist, rx(-lean * 0.6 + pitch * 0.25 + step.breath * 0.008)));
        body.turnBone(.chest, mul(twist, rx(-lean * 0.4 + pitch * 0.25 + step.breath * 0.012)));
        body.turnBone(.neck, mul(back(twist), rx(lean * 0.5 + pitch * 0.2)));
        body.turnBone(.head, mul(back(twist), rx(lean * 0.5 + pitch * 0.3 + drift)));
    }

    /// The hips carry everything: they sink when the knees bend, and bob twice in two steps.
    fn moveHips(self: *const Gait, body: *Body, step: Step) void {
        const model = body.model;
        const bend = 1 - @cos(step.squat);
        const bob = 0.035 * (1 - @abs(@cos(step.phase))) * step.amount * (1 + step.run);
        const fall = self.lying * self.lying * (3 - 2 * self.lying);
        const hip_height = model.rest[model.node(.hips).?].p[1];

        body.hips = .{ 0, -model.legs * (bend + bob) - fall * hip_height * 0.88, 0 };
        const twist = ry(-@sin(step.phase) * 0.06 * step.amount - step.aside * 0.25 * step.amount);
        const sway = rz(@sin(step.phase) * 0.03 * step.amount);
        body.turnBone(.hips, mul(rx(fall * 1.5), mul(twist, sway)));
    }

    fn curlFingers(body: *Body, side: Side, curl: f32) void {
        const thumb_bones = 3;
        const hand_bones = 15;
        for (0..hand_bones) |i| {
            const bone: Bone = @fromBackingInt(@intCast(@backingInt(side.first_finger) + i));
            const q = if (i < thumb_bones) ry(-side.sign * curl * 0.35) else rz(side.sign * curl * 0.75);
            body.turnBone(bone, q);
        }
    }

    /// Brings both hands to what they hold.
    pub fn reach(self: *const Gait, body: *Body, look: DrawBody) void {
        if (self.holding <= 0.01) return;
        const way = rx(look.pitch);
        const ahead = rotation.turn(way, .{ 0, 0, -1 });
        const below = rotation.turn(way, .{ 0, -1, 0 });
        const size = splat(1 / body.model.scale);
        const right_hand = self.bar.begin + ahead * splat(self.bar.right_hand) + below * splat(0.07);
        const left_hand = self.bar.begin + ahead * splat(self.bar.left_hand) + below * splat(0.075);

        // From arms out and palms down to: right palm turned left, left palm turned up.
        const right_palm = mul(way, mul(rz(-half_turn * 0.85), ry(half_turn * 0.9)));
        const left_palm = mul(way, mul(rz(2.5), ry(-half_turn * 0.75)));

        self.bendArm(body, right, right_hand * size, .{ 0.75, -1, 0.35 }, right_palm);
        self.bendArm(body, left, left_hand * size, .{ -0.45, -1, 0 }, left_palm);
    }

    /// Puts the wrist at `goal`, with the elbow toward `elbow_side`.
    fn bendArm(self: *const Gait, body: *Body, side: Side, goal: V3, elbow_side: V3, palm: Q) void {
        const model = body.model;
        const upper = model.node(side.upper_arm).?;
        const lower = model.node(side.lower_arm).?;
        const hand = model.node(side.hand).?;

        const shoulder = body.places[upper].p;
        const upper_length = math.length(body.places[lower].p - shoulder);
        const lower_length = math.length(body.places[hand].p - body.places[lower].p);
        const shortest = @abs(upper_length - lower_length) * 1.05 + 1e-4;
        const longest = (upper_length + lower_length) * 0.995;
        const far = math.clamp(math.length(goal - shoulder), shortest, longest);
        const way = math.normalize(goal - shoulder);

        // The angle at the shoulder, from the three sides of the triangle.
        const sides = upper_length * upper_length + far * far - lower_length * lower_length;
        const cosine = math.clamp(sides / (2 * upper_length * far), -1, 1);
        const out = math.normalize(elbow_side - way * splat(math.dot(elbow_side, way)));
        const elbow = shoulder + way * splat(upper_length * cosine) + out * splat(upper_length * @sqrt(1 - cosine * cosine));

        self.point(body, upper, body.places[lower].p - shoulder, elbow - shoulder);
        self.point(body, lower, body.places[hand].p - body.places[lower].p, shoulder + way * splat(far) - body.places[lower].p);

        const wrist = mul(back(body.above(hand).q), mul(palm, model.rest[hand].q));
        body.turns[hand] = mix(body.turns[hand], wrist, self.holding);
        body.placeFrom(@min(hand, upper));
    }

    /// Turns a node so that what lay along `was` lies along `goal`.
    fn point(self: *const Gait, body: *Body, n: usize, was: V3, goal: V3) void {
        const turned = mul(rotation.between(math.normalize(was), math.normalize(goal)), body.places[n].q);
        body.turns[n] = mix(body.turns[n], mul(back(body.above(n).q), turned), self.holding);
        body.placeFrom(n);
    }
};

fn asNumber(yes: bool) f32 {
    return if (yes) 1 else 0;
}
