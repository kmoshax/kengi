//! How a body stands, walks, jumps, gives way, and holds something. No recorded animation: everything follows from where it goes.
const std = @import("std");
const math = @import("math");
const DrawBody = @import("share.zig").DrawBody;
const Grasp = @import("grasp.zig").Grasp;
const Section = @import("grasp.zig").Section;
const Grip = @import("share.zig").Grip;
const Model = @import("model.zig").Model;
const Body = @import("body.zig").Body;
const bow = @import("bow.zig");
const Climb = @import("climb.zig").Climb;
const Bone = @import("parts.zig").Bone;
const limbs = @import("limbs.zig");
const seated = @import("sit.zig");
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

/// Whatever pushes somebody, they keep on their feet and their hands on what they hold. In radians.
const most_pushed = 0.35;

/// Everything here follows what the game says a little later, so that nothing snaps.
pub const Gait = struct {
    steps: Steps = .{},
    bow: bow.Bow = .{},
    airborne: f32 = 0,
    /// How far each hand is at what it holds, from 0 to 1.
    holding: std.EnumArray(Side, f32) = .initFill(0),
    /// Seen from the feet. It is kept while the hands let go.
    held: Held = .{},
    climb: Climb = .{},

    /// How far the knees give way after a jump, in metres.
    landing: Spring = .{ .stiffness = 13, .damping = 0.9 },
    /// How far the upper body leans to the right and back, in radians, because something pushed it.
    lean: struct { aside: Spring = .{ .stiffness = 15, .damping = 0.5 }, back: Spring = .{ .stiffness = 15, .damping = 0.5 } } = .{},
    falls: f32 = 0,

    pub fn walk(self: *Gait, body: *Body, look: DrawBody, world: anytype, dt: f32) void {
        self.bow.follow(body.model, look, dt);
        self.approach(look, body.yaw, dt);
        self.steps.walk(body, look, world, dt);
        const step = self.nextStep(body);

        for ([_]Arm{ left, right }) |arm| {
            self.moveArm(body, arm, step);
            curlFingers(body, arm, 0.35 + 0.65 * self.holding.get(arm.side));
        }
        self.moveBack(body, look, step);
        self.moveHips(body, step);
    }

    pub fn sit(self: *Gait, body: *Body, look: DrawBody, dt: f32) void {
        self.approach(look, body.yaw, dt);
        const rests: Step = .{ .phase = 0, .amount = 0, .run = 0, .forward = 0, .breath = @sin(body.clock * 1.7), .twist = 0 };
        for ([_]Arm{ left, right }) |arm| {
            self.moveArm(body, arm, rests);
            curlFingers(body, arm, 0.35 + 0.65 * self.holding.get(arm.side));
        }
        seated.moveBack(body, look, rests.breath, self.held.squareTo(), self.holdingWithBoth() * self.held.apart());
        seated.placeHips(body, look.seat);
    }

    /// Whoever appears is as small already as they make themself, and holds what they hold.
    pub fn arrive(self: *Gait, model: *const Model, look: DrawBody) void {
        self.steps.forget();
        self.bow.arrive(model, look);
        self.climb.amount = asNumber(look.climbs);
        self.airborne = asNumber(isInAir(look));
        for (std.enums.values(Side)) |side| self.holding.set(side, asNumber(isHolding(look, side)));
    }

    /// Whoever has both hands at something stands in another way than whoever has one free.
    pub fn holdingWithBoth(self: *const Gait) f32 {
        return @min(self.holding.get(.left), self.holding.get(.right));
    }

    fn approach(self: *Gait, look: DrawBody, yaw: f32, dt: f32) void {
        const facing = ry(-yaw);
        self.airborne += (asNumber(isInAir(look)) - self.airborne) * (1 - @exp(-dt * 12));
        for (std.enums.values(Side)) |side| {
            const amount = self.holding.getPtr(side);
            amount.* += (asNumber(isHolding(look, side)) - amount.*) * (1 - @exp(-dt * 10));
        }
        self.held.follow(look, yaw, dt);

        const push = rotation.turn(facing, look.push) * splat(0.5);
        const pushed = push * splat(@min(1, most_pushed / @max(math.length(push), 1e-6)));
        self.lean.aside.follow(pushed[0], dt);
        self.lean.back.follow(pushed[2], dt);

        const has_landed = look.grounded and self.falls > 0;
        if (has_landed) self.landing.speed += @min(self.falls, 8) * 0.55;
        self.falls = if (!isInAir(look)) 0 else @max(0, -look.velocity[1]);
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
        breath: f32,
        /// How far the hips are turned from the chest.
        twist: f32,
    };

    fn nextStep(self: *const Gait, body: *const Body) Step {
        const pace = self.steps.pace;
        const phase = self.steps.stride * 2 * std.math.pi;
        const amount = pace.amount * (1 - self.airborne);
        const steps_twist = -@cos(phase) * 0.09 * amount * self.steps.forward(body);
        return .{
            .phase = phase,
            .amount = amount,
            .run = pace.run,
            .forward = self.steps.forward(body),
            .breath = @sin(body.clock * 1.7),
            .twist = steps_twist + self.steps.turned(body) * 0.5 - self.steps.sideways(body) * 0.25,
        };
    }

    fn moveArm(self: *const Gait, body: *Body, arm: Arm, step: Step) void {
        const sign = arm.side.sign();
        // An arm swings against its leg.
        const swing = -@cos(step.phase + arm.side.ahead() * 2 * std.math.pi) * (0.35 + 0.35 * step.run) * step.amount * step.forward;
        const down = 1.22 - 0.10 * step.run - 0.5 * self.airborne;
        const loose = mul(rx(swing), rz(sign * (down + step.breath * 0.01)));
        const loose_bend = 0.25 + 0.95 * step.run * step.amount + 0.3 * self.airborne;

        const holding = self.holding.get(arm.side);
        const held = if (arm.side == .right) mul(rx(0.55), rz(-0.95)) else mul(mul(ry(-0.45), rx(1.05)), rz(1.05));
        const held_bend: f32 = if (arm.side == .right) 1.75 else 0.75;

        body.turnBone(arm.limb.upper, mix(loose, held, holding));
        body.turnBone(arm.limb.lower, ry(-sign * std.math.lerp(loose_bend, held_bend, holding)));
        body.turnBone(arm.limb.end, rotation.none);
    }

    fn moveBack(self: *const Gait, body: *Body, look: DrawBody, step: Step) void {
        const pitch = math.clamp(look.pitch, -1.2, 1.2);
        const beside_ladder = self.climb.amount;
        // On a ladder only the head goes where they look, and nobody looks through their own back.
        const back_pitch = pitch * (1 - beside_ladder);
        const head_yaw = @sin(rotation.shortest(look.yaw - body.yaw)) * beside_ladder;
        const lean = 0.04 * step.amount + 0.16 * step.run * step.amount * step.forward + self.bow.lean() + self.landing.at * 1.2;
        const drift = @sin(body.clock * 0.6) * 0.015;

        // The chest turns against the hips, so that shoulders and head stay where they look.
        // Whoever points ahead with something in both hands brings the left shoulder forward.
        const aside = 0.5 * self.holdingWithBoth() * self.held.pointsAhead() * (1 - beside_ladder);
        const against = ry(-step.twist * 0.75 - aside * 0.5);
        const pushed = mul(rz(-self.lean.aside.at - look.leans / 2), rx(self.lean.back.at));

        body.turnBone(.spine, mul(mul(against, pushed), rx(-lean * bow.by_spine + back_pitch * 0.25 + step.breath * 0.008)));
        body.turnBone(.chest, mul(mul(against, pushed), rx(-lean * (1 - bow.by_spine) + back_pitch * 0.25 + step.breath * 0.012)));
        const steady = mul(ry(step.twist * 0.25 + aside * 0.5), back(pushed));
        const side, const up = body.gaze.head;
        body.turnBone(.neck, mul(mul(steady, ry(side * 0.4 + head_yaw * 0.4)), rx(lean * bow.by_neck + pitch * 0.2 + up * 0.4)));
        body.turnBone(.head, mul(ry(aside * 0.5 + side * 0.6 + head_yaw * 0.6), rx(lean * (1 - bow.by_neck) + pitch * 0.3 + up * 0.6 + drift)));
    }

    /// The hips carry everything. In a walk they are highest over the standing leg, in a run lowest.
    fn moveHips(self: *const Gait, body: *Body, step: Step) void {
        const model = body.model;
        const over_left_foot = step.phase - self.steps.pace.ground_part * std.math.pi;
        const bob = @cos(over_left_foot * 2) * std.math.lerp(0.012, -0.035, step.run) * step.amount;
        const bend = 0.02 * self.airborne + 0.012 + 0.03 * step.run * step.amount;

        const aside = -@cos(over_left_foot) * 0.02 * step.amount * (1 - step.run * 0.5);
        const height = model.legs * (bob - bend) - self.landing.at / model.scale;
        const from_ladder = 0.08 / model.scale * self.climb.amount;
        body.hips = V3{ aside * model.legs, height, from_ladder } + self.bow.hips(model);

        const sway = rz(@cos(over_left_foot) * 0.03 * step.amount);
        body.turnBone(.hips, mul(ry(step.twist), sway));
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

    /// Brings the feet to the ground and the hands to what they hold.
    pub fn reach(self: *Gait, body: *Body, look: DrawBody, dt: f32) void {
        if (look.sits) seated.reach(body, look.seat) else self.steps.reach(body, dt);
        for ([_]Arm{ right, left }) |arm| if (self.holding.get(arm.side) > 0.01) self.hold(body, arm, self.graspWithin(body, arm.side), self.elbowOf(arm.side));
    }

    /// Nobody sees where these arms begin. So the hands come first, then the elbows, and the shoulders are wherever that ends.
    pub fn raiseArms(self: *Gait, body: *Body, look: DrawBody, dt: f32) void {
        const turned = rx(look.pitch);
        for (std.enums.values(Side)) |side| self.holding.set(side, asNumber(isHolding(look, side)));
        self.held.follow(look, look.yaw, dt);
        body.hips = @splat(0);
        body.arms_moved = .initFill(@splat(0));
        body.turnBone(.hips, turned);
        for ([_]Arm{ left, right }) |arm| curlFingers(body, arm, 1);
        body.placeFrom(0);

        // An arm that holds nothing hangs below, where nobody sees it.
        const all = [_]Arm{ right, left };
        const first: usize = if (isHolding(look, .right)) 0 else 1;
        const arms = all[first..if (isHolding(look, .left)) 2 else 1];
        var room: [all.len]Raised = undefined;
        const raised = room[0..arms.len];

        // The chest is between the shoulders, so that no sleeve is pulled away from its arm.
        var away: V3 = @splat(0);
        for (arms, raised) |arm, *one| {
            one.* = .to(body, arm, self.graspOf(body, arm.side), turned);
            away += one.shoulder - shoulderOf(body, arm);
        }
        body.hips = away / splat(@floatFromInt(@max(arms.len, 1)));
        body.placeFrom(0);

        for (arms, raised) |arm, one| {
            body.arms_moved.set(arm.side, one.shoulder - shoulderOf(body, arm));
            body.placeFrom(body.model.node(arm.limb.upper).?);
            self.hold(body, arm, self.graspOf(body, arm.side), one.elbow - one.shoulder);
        }
    }

    /// An arm that comes from below into the picture, and stays out of the way of the eye.
    const Raised = struct {
        elbow: V3,
        shoulder: V3,

        /// How much a lower arm comes from its own side. The left one reaches across to what the right one has beside it.
        const sideways: std.EnumArray(Side, f32) = .init(.{ .left = 0.75, .right = 0.35 });

        fn to(body: *const Body, arm: Arm, grasp: Grasp, turned: rotation.Q) Raised {
            const inward = arm.side.sign();
            const from_below = rotation.turn(turned, math.normalize(V3{ inward * sideways.get(arm.side), 0.5, -0.65 }));
            const to_shoulder = rotation.turn(turned, math.normalize(V3{ -inward * 0.2, -0.5, 0.85 }));
            const lengths = limbs.lengths(body, arm.limb);

            // The nearer the lower arm comes to where the fingers point, the less the wrist bends.
            const lower = math.normalize(from_below + grasp.fingers * splat(0.25));
            const elbow = grasp.wrist(body) - lower * splat(lengths[1]);
            return .{ .elbow = elbow, .shoulder = elbow + to_shoulder * splat(lengths[0]) };
        }
    };

    fn hold(self: *const Gait, body: *Body, arm: Arm, grasp: Grasp, elbow: V3) void {
        limbs.bend(body, arm.limb, .{
            .place = grasp.wrist(body),
            .turn = grasp.turn(),
            .bends_toward = elbow,
            .amount = self.holding.get(arm.side),
        });
        grasp.close(body, self.holding.get(arm.side));
    }

    /// Where it points to. The right one stays beside whatever ends at the shoulder.
    fn elbowOf(self: *const Gait, side: Side) V3 {
        const alone: V3 = .{ side.sign() * -0.35, -1, 0.1 };
        const with_both: V3 = if (side == .right) .{ 1.1, -0.75, 0.2 } else .{ -0.45, -1, 0 };
        const beside_held = alone + (with_both - alone) * splat(self.holdingWithBoth() * (1 - self.held.apart()));
        const beside_ladder: V3 = .{ -side.sign() * 0.8, -1, 0.2 };
        return beside_held + (beside_ladder - beside_held) * splat(self.climb.amount);
    }

    /// Where a hand is that belongs to a whole body. A short arm holds something long further back.
    pub fn graspWithin(self: *const Gait, body: *const Body, side: Side) Grasp {
        var grasp = self.graspOf(body, side);
        const ahead = rotation.turn(self.held.along, .{ 0, 0, -1 });
        const too_far = beyond(body, armOf(side).limb, grasp.wrist(body), ahead);
        grasp.middle -= ahead * splat(too_far * (1 - self.climb.amount));
        // The way to its next place may lead further away than the arm is long.
        const missing = outOfReach(body, armOf(side).limb, grasp.wrist(body));
        const on_its_way = math.length(self.held.late.get(side)) / body.model.scale;
        grasp.middle -= missing * splat(@min(1, on_its_way / @max(1e-4, math.length(missing))));
        // Whoever stands over the end of a ladder only stretches a hand toward it.
        if (self.climb.amount > 0) grasp.middle -= outOfReach(body, armOf(side).limb, grasp.wrist(body));
        return grasp;
    }

    pub fn graspOf(self: *const Gait, body: *const Body, side: Side) Grasp {
        const at_held = self.held.graspOf(body, side);
        if (self.climb.amount == 0) return at_held;

        const on_ladder = self.rails(body).graspOf(body, side);
        var grasp = at_held.toward(on_ladder, self.climb.amount);
        grasp.middle += (on_ladder.middle - at_held.middle) * splat(self.climb.amount);
        grasp.section = at_held.section.toward(on_ladder.section, self.climb.amount);
        grasp.tips *= 1 - self.climb.amount;
        if (self.climb.amount > 0.3) grasp.points_at = null;
        return grasp;
    }

    /// The ladder as something that both hands hold.
    fn rails(self: *const Gait, body: *const Body) Held {
        const ladder = self.climb.ladder;
        return .{
            .begin = rotation.turn(ry(-body.yaw), @as(V3, ladder.middle) - body.feet),
            .along = ry(ladder.yaw - body.yaw),
            .right_hand = self.climb.gripOf(.right, body.feet[1]),
            .left_hand = self.climb.gripOf(.left, body.feet[1]),
        };
    }
};

fn isInAir(look: DrawBody) bool {
    return !look.grounded and !look.climbs;
}

pub fn isHolding(look: DrawBody, side: Side) bool {
    const grip = if (side == .right) look.right_hand else look.left_hand;
    return grip.is_closed or look.climbs;
}

/// Something in one or both hands, seen from the body.
const Held = struct {
    begin: V3 = @splat(0),
    along: rotation.Q = rotation.none,
    right_hand: Grip = .{},
    left_hand: Grip = .{},
    /// How far each hand still is from where it should hold, because that changed at once.
    late: std.EnumArray(Side, V3) = .initFill(@splat(0)),

    /// A hand that lets go keeps its place on it.
    fn follow(self: *Held, look: DrawBody, yaw: f32, dt: f32) void {
        if (!look.right_hand.is_closed and !look.left_hand.is_closed) return;
        self.begin = rotation.turn(ry(-yaw), @as(V3, look.held) - @as(V3, look.feet));
        self.along = rotation.ofAngles(.{ .yaw = look.held_yaw - yaw, .pitch = look.held_pitch, .roll = look.held_roll });
        if (look.right_hand.is_closed) self.hold(.right, &self.right_hand, look.right_hand, dt);
        if (look.left_hand.is_closed) self.hold(.left, &self.left_hand, look.left_hand, dt);
    }

    /// Whatever the game breaks off, the hand goes to its next place on a way that one can see.
    fn hold(self: *Held, side: Side, grip: *Grip, wanted: Grip, dt: f32) void {
        const quickest = 6;
        const late = self.late.getPtr(side);
        const moved = @as(V3, grip.place) - @as(V3, wanted.place);
        if (grip.is_closed and math.length(moved) > quickest * dt + 0.02) late.* += moved;
        late.* *= splat(@exp(-dt * 16));
        grip.* = wanted;
    }

    /// From 0 to 1.
    fn pointsAhead(self: Held) f32 {
        return @max(0, -rotation.turn(self.along, .{ 0, 0, -1 })[2]);
    }

    /// Whether each hand is on its own side, as on a steering wheel, and not one behind the other. From 0 to 1.
    fn apart(self: Held) f32 {
        return math.clamp((self.toRight()[0] - 0.15) / 0.1, 0, 1);
    }

    /// Where somebody faces whose shoulders are as far from one hand as from the other.
    fn squareTo(self: Held) f32 {
        const to_right = self.toRight();
        return std.math.atan2(-to_right[2], to_right[0]);
    }

    /// From the left hand to the right one.
    fn toRight(self: Held) V3 {
        const way = @as(V3, self.right_hand.place) - @as(V3, self.left_hand.place);
        return rotation.turn(self.along, .{ way[0], way[1], -way[2] });
    }

    /// The left palm is under what goes along, and the right one more to its side. Around a handle both come from behind.
    fn graspOf(self: Held, body: *const Body, side: Side) Grasp {
        const grip = if (side == .right) self.right_hand else self.left_hand;
        const lying: Holding = if (side == .right) across else below;
        const standing: Holding = .{
            .facing = .{ side.sign() * 0.92, 0, 0.38 },
            .tilt = 0,
            .thumb = .{ .{ 0.7, 0.2, 0.55 }, .{ 0.95, 0.2, 0.15 }, .{ 0.95, 0.3, 0 } },
        };

        const upright = @sin(grip.stands);
        const along: V3 = .{ 0, upright, -@cos(grip.stands) };
        const between = lying.facing * splat(1 - upright) + standing.facing * splat(upright);
        const facing = math.normalize(between - along * splat(math.dot(between, along)));

        var thumb: Grasp.ThumbWays = undefined;
        for (&thumb, lying.thumb, standing.thumb) |*way, one, other| way.* = one * splat(1 - upright) + other * splat(upright);

        const metre = 1 / body.model.scale;
        const turned = self.along;
        var grasp: Grasp = .init(
            side,
            self.placeOn(body, @as(V3, grip.place) + self.late.get(side)),
            rotation.turn(turned, along),
            sectionOf(grip, turned, metre),
            rotation.turn(turned, facing),
            std.math.lerp(lying.tilt, standing.tilt, upright),
            thumb,
            metre,
        );
        const way: f32 = if (along[2] > 0.5) -1 else 1;
        if (grip.over > 0) grasp = grasp.toward(.init(
            side,
            grasp.middle,
            rotation.turn(turned, .{ 0, 0, way }),
            grasp.section,
            rotation.turn(turned, .{ side.sign() * 0.5 * way, -0.866, 0 }),
            -0.6,
            across.thumb,
            metre,
        ), grip.over);
        grasp.tips = grip.tips;
        if (grip.points) grasp.points_at = self.placeOn(body, grip.points_at);
        return grasp;
    }

    fn sectionOf(grip: Grip, turned: rotation.Q, metre: f32) Section {
        const half_thick = grip.thick * 0.5 * metre;
        if (grip.deep == 0) return .{ .radius = half_thick };

        const round_edge = 0.6;
        const half_deep = grip.deep * 0.5 * metre;
        const radius = @min(half_thick, half_deep) * round_edge;
        const thick_side: V3 = .{ half_thick - radius, 0, 0 };
        const deep_side = V3{ 0, @cos(grip.stands), @sin(grip.stands) } * splat(half_deep - radius);
        return .{ .sides = .{ rotation.turn(turned, thick_side), rotation.turn(turned, deep_side) }, .radius = radius };
    }

    /// Something that is so far to the right, up and ahead of where it begins.
    fn placeOn(self: Held, body: *const Body, away: [3]f32) V3 {
        const place: V3 = .{ away[0], away[1], -away[2] };
        return (self.begin + rotation.turn(self.along, place)) / splat(body.model.scale);
    }
};

/// How a hand lies on something that points ahead.
const Holding = struct { facing: V3, tilt: f32, thumb: Grasp.ThumbWays };
const below: Holding = .{
    .facing = .{ 0, 1, 0 },
    .tilt = 0.5,
    .thumb = .{ .{ 0.25, 0.5, 0.8 }, .{ 0.45, 0.6, 0.6 }, .{ 0.85, 0.1, 0.5 } },
};
const across: Holding = .{
    .facing = .{ -0.6, 0.8, 0 },
    .tilt = 0.8,
    .thumb = .{ .{ 0.1, 0.9, 0.4 }, .{ 0.7, 0.55, 0.35 }, .{ 0.95, -0.1, 0.3 } },
};

fn shoulderOf(body: *const Body, arm: Arm) V3 {
    return body.places[body.model.node(arm.limb.upper).?].p;
}

/// How far something has to come back along a line until an arm reaches it.
fn beyond(body: *const Body, arm: limbs.Limb, wrist: V3, ahead: V3) f32 {
    const from_shoulder = wrist - body.places[body.model.node(arm.upper).?].p;
    const along = math.dot(from_shoulder, ahead);
    const aside = math.length(from_shoulder - ahead * splat(along));
    const reach = limbs.length(body, arm) * 0.98;
    return @max(0, along - @sqrt(@max(0, reach * reach - aside * aside)));
}

/// What is missing on the way from the shoulder.
fn outOfReach(body: *const Body, arm: limbs.Limb, wrist: V3) V3 {
    const way = wrist - body.places[body.model.node(arm.upper).?].p;
    const reach = limbs.length(body, arm) * 0.98;
    return way * splat(@max(0, 1 - reach / math.length(way)));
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
