//! How a body stands, walks, falls, gives way, and holds something. No recorded animation: everything follows from where it goes.
const std = @import("std");
const math = @import("math");
const DrawBody = @import("share.zig").DrawBody;
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const limbs = @import("limbs.zig");
const Side = @import("steps.zig").Side;
const Steps = @import("steps.zig").Steps;
const rotation = math.rotation;
const V3 = math.V3;
const mul = rotation.mul;
const mix = rotation.mix;
const back = rotation.back;
const rx = rotation.rx;
const ry = rotation.ry;
const rz = rotation.rz;
const splat = math.splat;

const half_turn = std.math.pi / 2.0;

/// The arm of each side.
const Arm = struct {
    side: Side,
    limb: limbs.Limb,
    first_finger: Bone,
};
const left: Arm = .{
    .side = .left,
    .limb = .{ .upper = .leftUpperArm, .lower = .leftLowerArm, .end = .leftHand },
    .first_finger = .leftThumbMetacarpal,
};
const right: Arm = .{
    .side = .right,
    .limb = .{ .upper = .rightUpperArm, .lower = .rightLowerArm, .end = .rightHand },
    .first_finger = .rightThumbMetacarpal,
};

pub fn armOf(side: Side) Arm {
    return if (side == .left) left else right;
}

/// Everything here follows what the game says a little later, so that nothing snaps.
pub const Gait = struct {
    steps: Steps = .{},
    bent: f32 = 0,
    airborne: f32 = 0,
    lying: f32 = 0,
    holding: f32 = 0,
    /// Seen from the feet. It is kept while the hands let go.
    bar: Bar = .{},

    /// How far the knees give way after a jump, in metres.
    landing: Spring = .{ .stiffness = 13, .damping = 0.9 },
    /// How far the upper body leans to the right and back, in radians, because something pushed it.
    lean: struct { aside: Spring = .{ .stiffness = 15, .damping = 0.5 }, back: Spring = .{ .stiffness = 15, .damping = 0.5 } } = .{},
    falls: f32 = 0,

    const Bar = struct { begin: V3 = @splat(0), along: rotation.Q = rotation.none, right_hand: f32 = 0, left_hand: f32 = 0 };

    pub fn walk(self: *Gait, body: *Body, look: DrawBody, world: anytype, dt: f32) void {
        self.approach(look, dt);
        self.steps.walk(body, look, world, dt);
        const step = self.nextStep(body);

        for ([_]Arm{ left, right }) |arm| {
            self.moveArm(body, arm, step);
            curlFingers(body, arm, 0.35 + 0.65 * self.holding);
        }
        self.moveBack(body, look, step);
        self.moveHips(body, step);
    }

    fn approach(self: *Gait, look: DrawBody, dt: f32) void {
        const facing = ry(-look.yaw);
        self.bent += (look.bent - self.bent) * (1 - @exp(-dt * 12));
        self.airborne += (asNumber(!look.grounded) - self.airborne) * (1 - @exp(-dt * 12));
        self.lying += (look.lying - self.lying) * (1 - @exp(-dt * 7));
        self.holding += (asNumber(look.holds_bar) - self.holding) * (1 - @exp(-dt * 10));
        if (look.holds_bar) self.bar = .{
            .begin = rotation.turn(facing, @as(V3, look.bar) - @as(V3, look.feet)),
            .along = mul(ry(look.bar_yaw - look.yaw), rx(look.bar_pitch)),
            .right_hand = look.right_hand,
            .left_hand = look.left_hand,
        };

        const push = rotation.turn(facing, look.push);
        self.lean.aside.follow(push[0] * 0.5, dt);
        self.lean.back.follow(push[2] * 0.5, dt);

        const has_landed = look.grounded and self.falls > 0;
        if (has_landed) self.landing.speed += @min(self.falls, 8) * 0.55;
        self.falls = if (look.grounded) 0 else @max(0, -look.velocity[1]);
        self.landing.follow(0, dt);
    }

    /// What all limbs share in this picture.
    const Step = struct {
        /// From 0 to a full turn in two steps. The left foot comes down at 0.
        phase: f32,
        /// 0 when standing, 1 when walking.
        amount: f32,
        /// 0 when walking, 1 when running.
        run: f32,
        forward: f32,
        squat: f32,
        breath: f32,
        /// How far the hips are turned from the chest.
        twist: f32,
    };

    fn nextStep(self: *const Gait, body: *const Body) Step {
        const pace = self.steps.pace;
        const phase = self.steps.stride * 2 * std.math.pi;
        const amount = pace.amount * (1 - self.airborne) * (1 - self.lying);
        const steps_twist = -@cos(phase) * 0.09 * amount * self.steps.forward(body);
        return .{
            .phase = phase,
            .amount = amount,
            .run = pace.run,
            .forward = self.steps.forward(body),
            .squat = self.bent * 0.95 + self.airborne * 0.2,
            .breath = @sin(body.clock * 1.7),
            .twist = (steps_twist + self.steps.turned(body) * 0.5 - self.steps.sideways(body) * 0.25) * (1 - self.lying),
        };
    }

    fn moveArm(self: *const Gait, body: *Body, arm: Arm, step: Step) void {
        const sign = arm.side.sign();
        // An arm swings against its leg.
        const swing = -@cos(step.phase + arm.side.ahead() * 2 * std.math.pi) * (0.35 + 0.35 * step.run) * step.amount * step.forward;
        const down = 1.22 - 0.10 * step.run - 0.5 * self.airborne;
        const loose = mul(rx(swing), rz(sign * (down + step.breath * 0.01)));
        const loose_bend = 0.25 + 0.95 * step.run * step.amount + 0.3 * self.airborne;

        const held = if (arm.side == .right) mul(rx(0.55), rz(-0.95)) else mul(mul(ry(-0.45), rx(1.05)), rz(1.05));
        const held_bend: f32 = if (arm.side == .right) 1.75 else 0.75;

        body.turnBone(arm.limb.upper, mix(loose, held, self.holding));
        body.turnBone(arm.limb.lower, ry(-sign * std.math.lerp(loose_bend, held_bend, self.holding)));
        body.turnBone(arm.limb.end, rotation.none);
    }

    fn moveBack(self: *const Gait, body: *Body, look: DrawBody, step: Step) void {
        const pitch = math.clamp(look.pitch, -1.2, 1.2) * (1 - self.lying);
        const lean = 0.04 * step.amount + 0.16 * step.run * step.amount * step.forward + 0.30 * self.bent + self.landing.at * 1.2;
        const drift = @sin(body.clock * 0.6) * 0.015;

        // The chest turns against the hips, so that shoulders and head stay where they look.
        // Whoever holds something brings the left shoulder forward.
        const aside = 0.5 * self.holding;
        const against = ry(-step.twist * 0.75 - aside * 0.5);
        const pushed = mul(rz(-self.lean.aside.at), rx(self.lean.back.at));

        body.turnBone(.spine, mul(mul(against, pushed), rx(-lean * 0.6 + pitch * 0.25 + step.breath * 0.008)));
        body.turnBone(.chest, mul(mul(against, pushed), rx(-lean * 0.4 + pitch * 0.25 + step.breath * 0.012)));
        const steady = mul(ry(step.twist * 0.25 + aside * 0.5), back(pushed));
        body.turnBone(.neck, mul(steady, rx(lean * 0.5 + pitch * 0.2)));
        body.turnBone(.head, mul(ry(aside * 0.5), rx(lean * 0.5 + pitch * 0.3 + drift)));
    }

    /// The hips carry everything. In a walk they are highest over the standing leg, in a run lowest.
    fn moveHips(self: *const Gait, body: *Body, step: Step) void {
        const model = body.model;
        const over_left_foot = step.phase - self.steps.pace.ground_part * std.math.pi;
        const bob = @cos(over_left_foot * 2) * std.math.lerp(0.012, -0.035, step.run) * step.amount;
        const bend = 1 - @cos(step.squat) + 0.012 + 0.03 * step.run * step.amount;
        const fall = self.lying * self.lying * (3 - 2 * self.lying);
        const hip_height = model.rest[model.node(.hips).?].p[1];

        const aside = -@cos(over_left_foot) * 0.02 * step.amount * (1 - step.run * 0.5);
        const height = model.legs * (bob - bend) - fall * hip_height * 0.88 - self.landing.at / model.scale;
        body.hips = .{ aside * model.legs, height, 0 };

        const sway = rz(@cos(over_left_foot) * 0.03 * step.amount);
        body.turnBone(.hips, mul(rx(fall * 1.5), mul(ry(step.twist), sway)));
    }

    fn curlFingers(body: *Body, arm: Arm, curl: f32) void {
        const thumb_bones = 3;
        const hand_bones = 15;
        const sign = arm.side.sign();
        for (0..hand_bones) |i| {
            const bone: Bone = @fromBackingInt(@intCast(@backingInt(arm.first_finger) + i));
            const q = if (i < thumb_bones) ry(-sign * curl * 0.35) else rz(sign * curl * 0.75);
            body.turnBone(bone, q);
        }
    }

    /// Brings the feet to the ground and both hands to what they hold.
    pub fn reach(self: *Gait, body: *Body, dt: f32) void {
        self.steps.reach(body, 1 - self.lying, dt);
        if (self.holding <= 0.01) return;
        const way = self.bar.along;

        // From arms out and palms down to: right palm turned left, left palm turned up.
        const right_palm = mul(way, mul(rz(-half_turn * 0.85), ry(half_turn * 0.9)));
        const left_palm = mul(way, mul(rz(2.5), ry(-half_turn * 0.75)));

        limbs.bend(body, right.limb, .{
            .place = self.grip(body, .right),
            .turn = right_palm,
            .bends_toward = .{ 0.75, -1, 0.35 },
            .amount = self.holding,
        });
        limbs.bend(body, left.limb, .{
            .place = self.grip(body, .left),
            .turn = left_palm,
            .bends_toward = .{ -0.45, -1, 0 },
            .amount = self.holding,
        });
    }

    /// Where a hand holds the bar, in the space of the model.
    pub fn grip(self: *const Gait, body: *const Body, side: Side) V3 {
        const below: f32 = if (side == .left) 0.075 else 0.07;
        const begin = (self.bar.begin + rotation.turn(self.bar.along, .{ 0, -below, 0 })) / splat(body.model.scale);
        const ahead = rotation.turn(self.bar.along, .{ 0, 0, -1 });
        const wanted = (if (side == .left) self.bar.left_hand else self.bar.right_hand) / body.model.scale;
        return begin + ahead * splat(@min(wanted, farthest(body, armOf(side).limb, begin, ahead)));
    }
};

/// How far along a line an arm reaches. A short arm holds something long further back.
fn farthest(body: *const Body, arm: limbs.Limb, begin: V3, ahead: V3) f32 {
    const shoulder = body.places[body.model.node(arm.upper).?].p - begin;
    const nearest = math.dot(shoulder, ahead);
    const aside = math.length(shoulder - ahead * splat(nearest));
    const reach = limbs.length(body, arm) * 0.98;
    return nearest + @sqrt(@max(0, reach * reach - aside * aside));
}

/// Follows something, swings a little past it, and comes to rest there.
const Spring = struct {
    stiffness: f32,
    /// With 1 it does not swing at all.
    damping: f32,
    at: f32 = 0,
    speed: f32 = 0,

    fn follow(self: *Spring, goal: f32, dt: f32) void {
        const step_count = 4;
        for (0..step_count) |_| {
            const pull = (goal - self.at) * self.stiffness * self.stiffness - self.speed * 2 * self.damping * self.stiffness;
            self.speed += pull * dt / step_count;
            self.at += self.speed * dt / step_count;
        }
    }
};

fn asNumber(yes: bool) f32 {
    return if (yes) 1 else 0;
}
