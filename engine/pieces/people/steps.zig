//! Where the feet are. One stays exactly where it was put down until it is lifted for the next step, and it is put down on what is
//! really there. Stairs, slopes, turning and walking backwards need no rules of their own.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const DrawBody = @import("share.zig").DrawBody;
const Body = @import("body.zig").Body;
const limbs = @import("limbs.zig");
const rotation = math.rotation;
const V3 = math.V3;
const mul = rotation.mul;
const rx = rotation.rx;
const ry = rotation.ry;
const splat = math.splat;

const full_turn = 2 * std.math.pi;

/// Slower than this is standing, in metres per second.
const slowest_walk = 0.4;
/// Seconds for a step on the spot.
const small_step = 0.26;
/// From the ankle to the ball of the foot, and how high the ankle is above the ground at least.
const ball = 0.12;
/// How far above and below the body there may be ground for its feet.
const highest = 0.65;
const lowest = 0.75;

const Foot = struct {
    /// Under the ankle, on the ground while it stands.
    at: V3 = @splat(0),
    yaw: f32 = 0,
    /// How far the toes point up.
    pitch: f32 = 0,
    slope: f32 = 0,

    /// How far it is on its way to the next place, from 0 to 1. Nothing while it stands.
    swing: ?f32 = null,
    /// How much of its time on the ground is over, from 0 to 1.
    stood: f32 = 0,
    lifted: struct { at: V3 = @splat(0), yaw: f32 = 0 } = .{},

    fn lift(self: *Foot) void {
        self.swing = 0;
        self.lifted = .{ .at = self.at, .yaw = self.yaw };
    }

    fn land(self: *Foot) void {
        self.swing = null;
        self.stood = 0;
    }
};

/// How the legs move at one speed.
pub const Pace = struct {
    velocity: V3 = @splat(0),
    speed: f32 = 0,
    /// 0 when walking, 1 when running.
    run: f32 = 0,
    /// 0 when standing, 1 when walking.
    amount: f32 = 0,
    /// Metres for two steps.
    cycle: f32 = 1,
    /// Which part of that time a foot is on the ground.
    ground_part: f32 = 0.6,

    fn of(velocity: V3, leg: f32) Pace {
        const speed = flat(velocity);
        const run = math.clamp((speed - 2) / 3, 0, 1);
        const cycle = leg * (std.math.lerp(1.1, 1.65, @min(1, speed / 2)) + 1.8 * run);
        return .{
            .velocity = .{ velocity[0], 0, velocity[2] },
            .speed = speed,
            .run = run,
            .amount = @min(1, speed / 1.2),
            .cycle = cycle,
            // No leg reaches further, so whoever runs is in the air for most of the time.
            .ground_part = @min(0.62, leg * 0.9 / cycle),
        };
    }

    fn walks(self: Pace) bool {
        return self.speed > slowest_walk;
    }

    fn groundTime(self: Pace) f32 {
        return self.ground_part * self.cycle / self.speed;
    }

    fn swingTime(self: Pace) f32 {
        return if (self.walks()) (1 - self.ground_part) * self.cycle / self.speed else small_step;
    }
};

const sides = std.enums.values(Side);
pub const Side = enum {
    left,
    right,

    /// 1 on the left and -1 on the right.
    pub fn sign(self: Side) f32 {
        return if (self == .left) 1 else -1;
    }

    /// How much of two steps this leg is ahead of the left one.
    pub fn ahead(self: Side) f32 {
        return if (self == .left) 0 else 0.5;
    }

    pub fn leg(self: Side) limbs.Limb {
        return switch (self) {
            .left => .{ .upper = .leftUpperLeg, .lower = .leftLowerLeg, .end = .leftFoot },
            .right => .{ .upper = .rightUpperLeg, .lower = .rightLowerLeg, .end = .rightFoot },
        };
    }
};

pub const Steps = struct {
    feet: std.EnumArray(Side, Foot) = .initFill(.{}),
    pace: Pace = .{},
    /// How much of two steps is done, from 0 to 1. The left foot comes down at 0.
    stride: f32 = 0,
    /// Where the body was in the last picture. Nothing for somebody who just appeared.
    body_was_at: ?V3 = null,
    /// How far the hips sink so that both feet reach the ground.
    drop: f32 = 0,

    pub fn forget(self: *Steps) void {
        self.body_was_at = null;
    }

    pub fn walk(self: *Steps, body: *const Body, look: DrawBody, world: anytype, dt: f32) void {
        const leg = limbs.length(body, Side.left.leg()) * body.model.scale;
        const soon = 1 - @exp(-dt * 14);
        self.pace = .of(self.pace.velocity + (@as(V3, look.velocity) - self.pace.velocity) * splat(soon), leg);

        const moved = body.feet - (self.body_was_at orelse self.appear(body, world));
        self.body_was_at = body.feet;
        if (look.grounded) self.step(body, world, dt) else self.hang(body, moved, dt);
        for (sides) |side| self.roll(self.feet.getPtr(side), dt);
    }

    fn appear(self: *Steps, body: *const Body, world: anytype) V3 {
        for (sides) |side| {
            const at = self.home(body, side);
            self.feet.set(side, .{ .at = onGround(world, body, at), .yaw = self.homeYaw(body, side) });
        }
        self.drop = 0;
        return body.feet;
    }

    fn step(self: *Steps, body: *const Body, world: anytype, dt: f32) void {
        const pace = self.pace;
        if (pace.walks()) self.stride = @mod(self.stride + pace.speed * dt / pace.cycle, 1);

        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            if (foot.swing == null and self.mustLift(body, side)) foot.lift();
            if (foot.swing) |swing| {
                self.carry(body, side, world, swing + dt / pace.swingTime());
            } else {
                foot.at[1] = groundUnder(world, body, foot.at) orelse foot.at[1];
                foot.stood += if (pace.walks()) dt / pace.groundTime() else -foot.stood;
            }
        }
    }

    fn mustLift(self: *const Steps, body: *const Body, side: Side) bool {
        const foot = self.feet.get(side);
        const other = self.feet.get(if (side == .left) .right else .left);
        const away = flat(foot.at - self.home(body, side));

        if (self.pace.walks()) {
            const phase = @mod(self.stride + side.ahead(), 1) - self.pace.ground_part;
            const is_time = phase > 0 and phase < (1 - self.pace.ground_part) * 0.6;
            return is_time or away > limbs.length(body, side.leg()) * body.model.scale * 0.8;
        }
        const twisted = @abs(shortest(self.homeYaw(body, side) - foot.yaw));
        return other.swing == null and (away > 0.13 or twisted > 0.55);
    }

    /// Through the air to where it will stand. That place changes with every turn on the way.
    fn carry(self: *Steps, body: *const Body, side: Side, world: anytype, swing: f32) void {
        const foot = self.feet.getPtr(side);
        const pace = self.pace;
        const part = @min(swing, 1);
        const goal = onGround(world, body, self.nextPlace(body, side, 1 - part));
        const goal_yaw = self.homeYaw(body, side);

        const gone = part * part * (3 - 2 * part);
        const from = foot.lifted.at;
        const rise = goal[1] - from[1];
        // Up a stair the foot rises first, and down a stair it sinks last.
        const risen = if (rise > 0) @sin(@min(1, part * 1.7) * full_turn / 4) else 1 - @cos(@max(0, part * 1.4 - 0.4) * full_turn / 4);
        const lift = std.math.lerp(0.06, 0.24, pace.run) + @min(0.06, @abs(rise) * 0.3);

        foot.at = from + (goal - from) * splat(gone);
        foot.at[1] = from[1] + rise * risen + lift * @sin(std.math.pow(f32, part, 0.8) * std.math.pi);
        foot.yaw = foot.lifted.yaw + shortest(goal_yaw - foot.lifted.yaw) * gone;
        foot.swing = part;
        if (swing < 1) return;

        foot.land();
        foot.slope = slopeAt(world, body, goal, goal_yaw);
    }

    /// Where the foot has to come down so that the body passes over it.
    fn nextPlace(self: *const Steps, body: *const Body, side: Side, swing_left: f32) V3 {
        const pace = self.pace;
        const here = self.home(body, side);
        if (!pace.walks()) return here;
        const ahead = 0.42 * pace.groundTime();
        return here + pace.velocity * splat(swing_left * pace.swingTime() + ahead);
    }

    /// In the air the legs come along, one a little in front of the other.
    fn hang(self: *Steps, body: *const Body, moved: V3, dt: f32) void {
        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            const ahead = ry(body.yaw);
            const goal = self.home(body, side) + rotation.turn(ahead, .{ 0, 0.14 + 0.09 * side.sign(), -0.14 * side.sign() });
            foot.at += moved;
            foot.at += (goal - foot.at) * splat(1 - @exp(-dt * 9));
            foot.yaw = self.homeYaw(body, side);
            foot.lift();
            foot.swing = 0.35;
        }
    }

    /// The heel comes up before the foot is lifted, and touches the ground first when it is put down.
    fn roll(self: *const Steps, foot: *Foot, dt: f32) void {
        const pace = self.pace;
        const goal = if (foot.swing) |swing|
            std.math.lerp(-0.75 - 0.35 * pace.run, 0.28 * (1 - pace.run), @min(1, swing * 1.25)) * pace.amount
        else
            math.clamp((foot.stood - 0.55) / 0.45, 0, 1) * std.math.lerp(-0.7, -1.0, pace.run) * pace.amount;
        foot.pitch += (goal - foot.pitch) * (1 - @exp(-dt * 26));
    }

    /// Where a foot is when nobody moves.
    fn home(self: *const Steps, body: *const Body, side: Side) V3 {
        const model = body.model;
        const hip = model.rest[model.node(side.leg().upper).?].p[0] * model.scale;
        const standing = 1 - self.pace.amount;
        const aside = hip * (1.15 - 0.55 * self.pace.run) - side.sign() * 0.035 * standing;
        return body.feet + rotation.turn(ry(body.yaw), .{ aside, 0, -0.09 * side.sign() * standing });
    }

    fn homeYaw(self: *const Steps, body: *const Body, side: Side) f32 {
        const outward = side.sign() * std.math.lerp(0.22, 0.05, self.pace.amount);
        return body.yaw + outward + self.sideways(body) * -0.45;
    }

    /// From -1, straight to the left, to 1, straight to the right.
    pub fn sideways(self: *const Steps, body: *const Body) f32 {
        return self.along(body, .{ 1, 0, 0 });
    }

    pub fn forward(self: *const Steps, body: *const Body) f32 {
        return self.along(body, .{ 0, 0, -1 });
    }

    fn along(self: *const Steps, body: *const Body, way: V3) f32 {
        return math.dot(self.pace.velocity, rotation.turn(ry(body.yaw), way)) / @max(self.pace.speed, 1);
    }

    /// How far the feet are turned from the body, on average.
    pub fn turned(self: *const Steps, body: *const Body) f32 {
        var sum: f32 = 0;
        for (sides) |side| sum += shortest(self.feet.get(side).yaw - self.homeYaw(body, side));
        return math.clamp(sum * 0.5, -0.8, 0.8);
    }

    /// Brings the legs of a body that is already in its place to the feet.
    pub fn reach(self: *Steps, body: *Body, amount: f32, dt: f32) void {
        if (amount <= 0.01) return;
        self.sink(body, amount, dt);
        for (sides) |side| {
            const foot = self.feet.get(side);
            const aside = foot.yaw - body.yaw;
            limbs.bend(body, side.leg(), .{
                .place = body.toModel(self.ankle(body, side)),
                .turn = mul(ry(aside), rx(foot.pitch + foot.slope)),
                .bends_toward = rotation.turn(ry(aside * 0.6), .{ -0.08 * side.sign(), 0.05, -1 }),
                .amount = amount,
            });
        }
    }

    fn sink(self: *Steps, body: *Body, amount: f32, dt: f32) void {
        var needed: f32 = 0;
        for (sides) |side| {
            const is_on_its_way = (self.feet.get(side).swing orelse 1) < 0.75;
            if (is_on_its_way) continue;
            const hip = body.places[body.model.node(side.leg().upper).?].p;
            const way = hip - body.toModel(self.ankle(body, side));
            const longest = limbs.length(body, side.leg()) * 0.992;
            const aside = @min(math.length(V3{ way[0], 0, way[2] }), longest * 0.8);
            needed = @max(needed, way[1] - @sqrt(longest * longest - aside * aside));
        }
        self.drop += (needed - self.drop) * (1 - @exp(-dt * 30));
        body.hips[1] -= self.drop * amount;
        body.placeFrom(body.model.node(.hips).?);
    }

    /// A foot whose heel is up stands on its ball.
    fn ankle(self: *const Steps, body: *const Body, side: Side) V3 {
        const foot = self.feet.get(side);
        const model = body.model;
        const high = model.rest[model.node(side.leg().end).?].p[1] * model.scale;
        const pitch = foot.slope + @min(0, foot.pitch);
        const from_ball = rotation.turn(rx(pitch), .{ 0, high, ball });
        return foot.at + rotation.turn(ry(foot.yaw), from_ball - V3{ 0, 0, ball });
    }
};

fn onGround(world: anytype, body: *const Body, at: V3) V3 {
    return .{ at[0], groundUnder(world, body, at) orelse body.feet[1], at[2] };
}

/// Nothing over a hole, and nothing inside of a wall.
fn groundUnder(world: anytype, body: *const Body, at: V3) ?f32 {
    const above = V3{ at[0], body.feet[1] + highest, at[2] };
    const far = physics.ray(world, above, .{ 0, -1, 0 }, highest + lowest);
    const is_something = far > 1e-3 and far < highest + lowest;
    return if (is_something) above[1] - far else null;
}

/// How far the toes have to point up to lie on the ground. The edge of a stair is not a slope.
fn slopeAt(world: anytype, body: *const Body, at: V3, yaw: f32) f32 {
    const toes = groundUnder(world, body, at + rotation.turn(ry(yaw), .{ 0, 0, -ball })) orelse return 0;
    const slope = std.math.atan2(toes - at[1], ball);
    return if (@abs(slope) < 0.7) slope else 0;
}

fn flat(way: V3) f32 {
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}

/// The short way round.
fn shortest(angle: f32) f32 {
    return @mod(angle + std.math.pi, full_turn) - std.math.pi;
}
