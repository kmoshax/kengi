//! Holds two bodies together at one point, and says how far they may bend there.
const std = @import("std");
const math = @import("math");
const Body = @import("body.zig").Body;
const Matrix = @import("matrix.zig").Matrix;
const Mover = @import("mover.zig").Mover;
const Pace = @import("pace.zig").Pace;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const splat = math.splat;

/// What was pulled apart comes together no faster than this, in metres and in radians each second.
const fastest_pull = 30;
const fastest_turn = 40;

/// No joint reaches a limit that is further away than this within one part of a step.
const far_away = 0.3;

/// Every joint rubs a little, or what hangs in the air would swing for ever. This is how fast that alone would stop it, in radians
/// each second, each second.
const rubbing_brake = 8;

/// How two bodies hang together. Points, directions and angles are those of this moment, so join them while they are in a pose that
/// you know, and place them afterwards.
pub const Hold = union(enum) {
    ball: Ball,
    hinge: Hinge,

    /// Bends to every side, like a hip.
    pub const Ball = struct {
        at: V3,
        /// Which way the second body goes on from here.
        along: V3,
        /// The middle of where `along` may point, fixed to the first body. Left out, it is `along` itself.
        middle: ?V3 = null,
        /// How far `along` may get away from `middle`.
        cone: f32,
        /// How far the second body may turn around `along`, both ways.
        twist: f32,
    };

    /// Bends around one line only, like a knee.
    pub const Hinge = struct {
        at: V3,
        axis: V3,
        /// The second body turns around `axis` from `least` to `greatest`, and is at 0 now.
        least: f32,
        greatest: f32,
    };
};

/// Each body has a frame at the joint. In both, y is what the joint turns or twists around.
pub const Joint = extern struct {
    a: u16,
    b: u16,
    kind: enum(u32) { ball, hinge },
    at_a: [3]f32,
    at_b: [3]f32,
    frame_a: [4]f32,
    frame_b: [4]f32,
    cone: f32,
    least: f32,
    greatest: f32,
    /// The strongest turning force against bending.
    rubbing: f32,

    /// What it needed in the last step.
    pull: [3]f32 = @splat(0),
    bend: [2]f32 = @splat(0),
    stops: [3]f32 = @splat(0),
    rub: [3]f32 = @splat(0),

    const up: V3 = .{ 0, 1, 0 };

    pub fn init(a: u16, b: u16, body_a: *const Body, body_b: *const Body, hold: Hold) Joint {
        const mover_a: Mover = .of(body_a, false);
        const mover_b: Mover = .of(body_b, false);
        const at = switch (hold) {
            inline else => |kind| kind.at,
        };
        var frame_a: Q = undefined;
        var frame_b: Q = undefined;
        switch (hold) {
            .ball => |ball| {
                const along = math.normalize(ball.along);
                const middle = math.normalize(ball.middle orelse along);
                frame_a = rotation.between(up, middle);
                frame_b = rotation.mul(rotation.between(middle, along), frame_a);
            },
            .hinge => |hinge| {
                frame_a = rotation.between(up, math.normalize(hinge.axis));
                frame_b = frame_a;
            },
        }

        const arm_a = at - mover_a.position;
        const arm_b = at - mover_b.position;
        const inertia_a = inertiaAround(body_a, arm_a);
        const inertia_b = inertiaAround(body_b, arm_b);

        return .{
            .a = a,
            .b = b,
            .kind = switch (hold) {
                .ball => .ball,
                .hinge => .hinge,
            },
            .at_a = mover_a.turned.applyBack(arm_a),
            .at_b = mover_b.turned.applyBack(arm_b),
            .frame_a = rotation.mul(rotation.back(mover_a.rotation), frame_a),
            .frame_b = rotation.mul(rotation.back(mover_b.rotation), frame_b),
            .cone = switch (hold) {
                .ball => |ball| ball.cone,
                .hinge => 0,
            },
            .least = switch (hold) {
                .ball => |ball| -ball.twist,
                .hinge => |hinge| hinge.least,
            },
            .greatest = switch (hold) {
                .ball => |ball| ball.twist,
                .hinge => |hinge| hinge.greatest,
            },
            .rubbing = rubbing_brake * inertia_a * inertia_b / (inertia_a + inertia_b),
        };
    }

    /// How hard it is to swing a body that hangs at the end of `arm`.
    fn inertiaAround(body: *const Body, arm: V3) f32 {
        return @reduce(.Max, body.form.inertia(body.mass)) + body.mass * math.dot(arm, arm);
    }

    /// How far the two points are from each other.
    pub fn gap(self: *const Joint, a: *const Mover, b: *const Mover) V3 {
        return (b.position + b.turned.apply(self.at_b)) - (a.position + a.turned.apply(self.at_a));
    }

    pub fn bendingOf(self: *const Joint, a: *const Mover, b: *const Mover) Bending {
        const frame_a = rotation.mul(a.rotation, self.frame_a);
        const frame_b = rotation.mul(b.rotation, self.frame_b);
        const between = rotation.mul(rotation.back(frame_a), frame_b);

        const axis_a = rotation.turn(frame_a, up);
        const axis_b = rotation.turn(frame_b, up);
        const across = math.cross(axis_a, axis_b);
        const alike = math.dot(axis_a, axis_b);

        // Counted from the middle of what is allowed, so that it jumps around at the place that is furthest from it.
        const middle = (self.least + self.greatest) * 0.5;
        const angle = 2 * std.math.atan2(between[1], between[3]);
        return .{
            .axis_a = axis_a,
            .axis_b = axis_b,
            .sides = .{ rotation.turn(frame_a, .{ 1, 0, 0 }), rotation.turn(frame_a, .{ 0, 0, 1 }) },
            .across = across,
            .swing = std.math.atan2(math.length(across), alike),
            .twist = middle + withinHalfTurn(angle - middle),
            .twists_around = (axis_a + axis_b) / splat(@max(0.2, 1 + alike)),
        };
    }

    pub const Bending = struct {
        axis_a: V3,
        axis_b: V3,
        sides: [2]V3,
        across: V3,
        /// How far the two axes are from each other.
        swing: f32,
        twist: f32,
        /// How fast `twist` grows for each way to spin.
        twists_around: V3,
    };
};

fn withinHalfTurn(angle: f32) f32 {
    const turns = @round(angle / (2 * std.math.pi));
    return angle - turns * 2 * std.math.pi;
}

/// A joint while a part of a step is worked out.
pub const Working = struct {
    joint: *Joint,
    arm_a: V3,
    arm_b: V3,
    gap: V3,
    /// The impulse that gives the point, or the spin, a speed of 1.
    pull_weight: Matrix,
    spin_weight: Matrix,

    bends: [2]Turn,
    stops: [3]Turn,

    pub fn init(joint: *Joint, movers: []const Mover) Working {
        const a = &movers[joint.a];
        const b = &movers[joint.b];
        const arm_a = a.turned.apply(joint.at_a);
        const arm_b = b.turned.apply(joint.at_b);
        const bending = joint.bendingOf(a, b);
        const away = -math.normalize(bending.across);

        var self: Working = .{
            .joint = joint,
            .arm_a = arm_a,
            .arm_b = arm_b,
            .gap = joint.gap(a, b),
            .pull_weight = easeOf(a, arm_a).plus(easeOf(b, arm_b)).inverse(),
            .spin_weight = a.inverse_inertia.plus(b.inverse_inertia).inverse(),
            .bends = undefined,
            .stops = .{
                .init(a, b, bending.twists_around, bending.twist - joint.least),
                .init(a, b, -bending.twists_around, joint.greatest - bending.twist),
                .init(a, b, away, joint.cone - bending.swing),
            },
        };
        for (&self.bends, bending.sides) |*bend, side| bend.* = .init(a, b, side, math.dot(bending.across, side));
        return self;
    }

    /// The hinge has no cone, and the ball has nothing that must stay the same.
    fn stopCount(self: *const Working) usize {
        return if (self.joint.kind == .ball) 3 else 2;
    }

    fn bendCount(self: *const Working) usize {
        return if (self.joint.kind == .ball) 0 else 2;
    }

    pub fn start(self: *const Working, movers: []Mover) void {
        const joint = self.joint;
        const a = &movers[joint.a];
        const b = &movers[joint.b];
        for (self.stops[0..self.stopCount()], joint.stops[0..self.stopCount()]) |*stop, impulse| stop.give(a, b, impulse);
        for (self.bends[0..self.bendCount()], joint.bend[0..self.bendCount()]) |*bend, impulse| bend.give(a, b, impulse);
        a.twist(-@as(V3, joint.rub));
        b.twist(joint.rub);
        self.give(a, b, joint.pull);
    }

    pub fn solve(self: *const Working, movers: []Mover, pace: *const Pace, round: Pace.Round) void {
        const joint = self.joint;
        const a = &movers[joint.a];
        const b = &movers[joint.b];
        self.solveRubbing(a, b, pace);

        for (self.stops[0..self.stopCount()], joint.stops[0..self.stopCount()]) |*stop, *impulse| {
            const is_far_away = stop.mistake > far_away and impulse.* == 0;
            if (is_far_away) continue;

            const speed = stop.speed(a, b);
            const wanted = if (stop.mistake > 0)
                impulse.* - stop.weight * (speed + stop.mistake / pace.seconds)
            else
                pace.joint.correct(round, impulse.*, stop.weight, speed, stop.mistake, fastest_turn);
            stop.give(a, b, @max(0, wanted) - impulse.*);
            impulse.* = @max(0, wanted);
        }

        for (self.bends[0..self.bendCount()], joint.bend[0..self.bendCount()]) |*bend, *impulse| {
            const wanted = pace.joint.correct(round, impulse.*, bend.weight, bend.speed(a, b), bend.mistake, fastest_turn);
            bend.give(a, b, wanted - impulse.*);
            impulse.* = wanted;
        }

        self.solvePull(a, b, pace, round);
    }

    fn solveRubbing(self: *const Working, a: *Mover, b: *Mover, pace: *const Pace) void {
        const before: V3 = self.joint.rub;
        const rub = shortened(before - self.spin_weight.apply(b.spin - a.spin), self.joint.rubbing * pace.seconds);
        self.joint.rub = rub;
        a.twist(before - rub);
        b.twist(rub - before);
    }

    fn solvePull(self: *const Working, a: *Mover, b: *Mover, pace: *const Pace, round: Pace.Round) void {
        const speed = b.velocityAt(self.arm_b) - a.velocityAt(self.arm_a);
        const before: V3 = self.joint.pull;
        const soft = pace.joint;

        const pull = switch (round) {
            .settle => before - self.pull_weight.apply(speed),
            .correct => correct: {
                const together = shortened(self.gap * splat(soft.haste), fastest_pull);
                break :correct before * splat(1 - soft.forgets) - self.pull_weight.apply(speed + together) * splat(soft.strength);
            },
        };
        self.joint.pull = pull;
        self.give(a, b, pull - before);
    }

    fn give(self: *const Working, a: *Mover, b: *Mover, impulse: V3) void {
        a.push(self.arm_a, -impulse);
        b.push(self.arm_b, impulse);
    }
};

/// One way in which the second body spins against the first.
const Turn = struct {
    around: V3,
    /// How fast an impulse of 1 spins each body.
    spins_a: V3,
    spins_b: V3,
    /// The impulse that changes the speed by 1.
    weight: f32,
    /// Grows with the speed. For a stop it is the room that is left.
    mistake: f32,

    fn init(a: *const Mover, b: *const Mover, around: V3, mistake: f32) Turn {
        const spins_a = a.inverse_inertia.apply(around);
        const spins_b = b.inverse_inertia.apply(around);
        const ease = math.dot(around, spins_a + spins_b);
        return .{
            .around = around,
            .spins_a = spins_a,
            .spins_b = spins_b,
            .weight = if (ease > 1e-9) 1 / ease else 0,
            .mistake = mistake,
        };
    }

    fn speed(self: *const Turn, a: *const Mover, b: *const Mover) f32 {
        return math.dot(self.around, b.spin - a.spin);
    }

    fn give(self: *const Turn, a: *Mover, b: *Mover, impulse: f32) void {
        a.spin -= self.spins_a * splat(impulse);
        b.spin += self.spins_b * splat(impulse);
    }
};

fn easeOf(mover: *const Mover, arm: V3) Matrix {
    return .{ .x = easeFor(mover, arm, .{ 1, 0, 0 }), .y = easeFor(mover, arm, .{ 0, 1, 0 }), .z = easeFor(mover, arm, .{ 0, 0, 1 }) };
}

/// The speed at the end of `arm` when an impulse of 1 acts there.
fn easeFor(mover: *const Mover, arm: V3, impulse: V3) V3 {
    const spin = mover.inverse_inertia.apply(math.cross(arm, impulse));
    return impulse * splat(mover.inverse_mass) + math.cross(spin, arm);
}

fn shortened(way: V3, longest: f32) V3 {
    const far = math.length(way);
    return if (far > longest) way * splat(longest / far) else way;
}
