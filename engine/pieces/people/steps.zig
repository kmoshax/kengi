//! Where the feet are. One stays exactly where it was put down until it is lifted for the next step, and it is put down on what is
//! really there. Stairs, slopes, turning and walking backwards need no rules of their own.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const DrawBody = @import("share.zig").DrawBody;
const Body = @import("body.zig").Body;
const Climb = @import("climb.zig").Climb;
const limbs = @import("limbs.zig");
const rotation = math.rotation;
const V3 = math.V3;
const mul = rotation.mul;
const rx = rotation.rx;
const ry = rotation.ry;
const shortest = rotation.shortest;
const splat = math.splat;

const full_turn = 2 * std.math.pi;

/// Slower than this is standing, in metres per second.
const slowest_walk = 0.4;
/// Seconds for a step on the spot.
const small_step = 0.26;
/// How much of a step is done when nobody chooses another place for the foot any more, because it is almost there.
const last_choice = 0.7;
/// The same when there is nothing within reach to stand on. The foot stays so far on its way until there is.
const waiting = 0.85;
/// How fast a foot comes down at most, in metres per second.
const quickest_fall = 8;
/// How fast it goes up and along the ground at most.
const quickest_swing = 16;
/// From the ankle to the ball of the foot, and how high the ankle is above the ground at least.
pub const ball = 0.12;
/// How far the heel is behind it.
pub const heel = 0.04;
/// How far above and below the body there may be ground for its feet.
const highest = 0.55;
const lowest = 0.75;

const Foot = struct {
    /// Under the ankle, on the ground while it stands.
    at: V3 = @splat(0),
    yaw: f32 = 0,
    /// How far the toes point up.
    pitch: f32 = 0,
    slope: f32 = 0,
    /// How far in front of the ankle there still is ground under it. The heel comes up around that place.
    edge: f32 = ball,

    /// How far it is on its way to the next place, from 0 to 1. Nothing while it stands.
    swing: ?f32 = null,
    /// Whether it found nothing to stand on, and goes along with the body until it does.
    waits: bool = false,
    /// Where it will come down.
    goal: ?V3 = null,
    /// How high that is. Another stair than it thought does not make it jump.
    goes_to: ?f32 = null,
    /// How much higher than usual it goes, over what is in its way.
    raised: f32 = 0,
    /// How much of its time on the ground is over, from 0 to 1.
    stood: f32 = 0,
    lifted: struct { at: V3 = @splat(0), yaw: f32 = 0 } = .{},

    fn lift(self: *Foot) void {
        self.swing = 0;
        self.waits = false;
        self.goal = null;
        self.goes_to = null;
        self.raised = 0;
        self.lifted = .{ .at = self.at, .yaw = self.yaw };
    }

    /// The ground under it may move. Other ground, such as a rail above the foot that was too high to be seen before, takes a step.
    fn stay(self: *Foot, ground: f32) void {
        const same_ground = 0.06;
        if (@abs(ground - self.at[1]) < same_ground) self.at[1] = ground else self.lift();
    }

    fn land(self: *Foot, world: anytype, body: *const Body) void {
        self.swing = null;
        self.stood = 0;
        self.slope = slopeAt(world, body, self.at, self.yaw) orelse 0;
        self.edge = edgeAt(world, body, self.at, self.yaw);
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

    /// `rise` is how fast the ground goes up or down. The steeper it is, the shorter and quicker are the steps.
    fn of(velocity: V3, rise: f32, leg: f32) Pace {
        const speed = flat(velocity);
        const run = math.clamp((speed - 2) / 3, 0, 1);
        const steepness = @min(1, @abs(rise) / @max(speed, 1));
        const cycle = leg * (std.math.lerp(1.1, 1.65, @min(1, speed / 2)) + 1.8 * run) / (1 + 0.8 * steepness);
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

/// Begins and ends slowly.
fn smooth(part: f32) f32 {
    return part * part * (3 - 2 * part);
}

pub const Steps = struct {
    feet: std.EnumArray(Side, Foot) = .initFill(.{}),
    pace: Pace = .{},
    /// How much of two steps is done, from 0 to 1. The left foot comes down at 0.
    stride: f32 = 0,
    is_in_air: bool = false,
    /// Where the body was in the last picture. Nothing for somebody who just appeared.
    body_was_at: ?V3 = null,
    /// How far the hips sink so that both feet reach the ground.
    drop: f32 = 0,
    /// How fast the ground under the body rises, in metres per second.
    rise: f32 = 0,

    pub fn forget(self: *Steps) void {
        self.body_was_at = null;
    }

    pub fn walk(self: *Steps, body: *const Body, look: DrawBody, world: anytype, dt: f32) void {
        const leg = limbs.length(body, Side.left.leg()) * body.model.scale;
        const soon = 1 - @exp(-dt * 14);
        self.pace = .of(self.pace.velocity + (@as(V3, look.velocity) - self.pace.velocity) * splat(soon), self.rise, leg);

        const moved = body.feet - (self.body_was_at orelse self.appear(body, world));
        self.body_was_at = body.feet;
        if (dt > 0) self.rise += (moved[1] / dt - self.rise) * soon;
        if (look.climbs) {
            self.climb(body, dt);
        } else if (look.grounded) {
            if (self.is_in_air) self.touchDown(body, world);
            self.step(body, world, dt);
        } else self.hang(body, world, moved, dt);
        self.is_in_air = !look.grounded or look.climbs;
        for (sides) |side| self.roll(self.feet.getPtr(side), dt);
    }

    fn appear(self: *Steps, body: *const Body, world: anytype) V3 {
        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            foot.* = .{ .at = onGround(world, body, self.home(body, side)), .yaw = self.homeYaw(body, side) };
            foot.land(world, body);
        }
        self.drop = 0;
        self.rise = 0;
        return body.feet;
    }

    fn step(self: *Steps, body: *const Body, world: anytype, dt: f32) void {
        const pace = self.pace;
        if (pace.walks()) self.stride = @mod(self.stride + pace.speed * dt / pace.cycle, 1);

        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            if (foot.swing == null and self.mustLift(body, side)) foot.lift();
            if (foot.swing) |swing| {
                self.carry(body, side, world, swing + dt / pace.swingTime(), dt);
            } else {
                foot.stay(groundUnder(world, body, foot.at) orelse foot.at[1]);
                foot.stood += if (pace.walks()) dt / pace.groundTime() else -foot.stood;
            }
        }
    }

    fn mustLift(self: *const Steps, body: *const Body, side: Side) bool {
        const foot = self.feet.get(side);
        const other = self.feet.get(if (side == .left) .right else .left);
        const leg = limbs.length(body, side.leg()) * body.model.scale;
        const way = foot.at - self.home(body, side);
        const away = flat(way);
        const twisted = @abs(shortest(self.homeYaw(body, side) - foot.yaw));

        if (self.pace.walks()) {
            const phase = @mod(self.stride + side.ahead(), 1) - self.pace.ground_part;
            const is_time = phase > 0 and phase < (1 - self.pace.ground_part) * 0.6;
            const is_out_of_reach = math.length(way - V3{ 0, leg, 0 }) > leg * 1.15 or way[1] > highestFoot(body);
            return is_time or is_out_of_reach or twisted > 0.9;
        }
        // The other may never come down, where the ground is too deep. Neither waits for it once it stands far from its place.
        const is_far_off = away > 0.3;
        return is_far_off or other.swing == null and (away > 0.13 or twisted > 0.55);
    }

    /// Through the air to where it will stand. That place changes with every turn on the way.
    fn carry(self: *Steps, body: *const Body, side: Side, world: anytype, swing: f32, dt: f32) void {
        const foot = self.feet.getPtr(side);
        const pace = self.pace;
        const height_before = foot.at[1];
        const chooses = swing < last_choice or foot.waits or foot.goal == null;
        var goal = if (chooses) self.nextPlace(body, side, world, @max(0, 1 - swing)) else foot.goal.?;
        if (!chooses) goal[1] = groundNear(world, body.feet[1], goal) orelse goal[1];
        foot.goal = goal;
        const goal_yaw = self.homeYaw(body, side);

        const leg_reaches = goal[1] > body.feet[1] - (self.drop + limbs.length(body, side.leg()) * 0.08) * body.model.scale;
        const most: f32 = if (leg_reaches) 1 else @max(waiting, foot.swing.?);
        const part = @min(swing, most);
        foot.waits = part == most and !leg_reaches;

        const gone = smooth(part);
        const gone_before = smooth(foot.swing.?);
        const nearer = if (foot.waits) 1 - @exp(-dt * 11) else @min(1, (gone - gone_before) / @max(1e-4, 1 - gone_before));
        const from = foot.lifted.at;
        const expected = foot.goes_to orelse goal[1];
        const goes_to = expected + (goal[1] - expected) * (1 - @exp(-dt * 20 / @max(0.15, 1 - part)));
        foot.goes_to = goes_to;
        const rise = goes_to - from[1];
        // Up a stair the foot rises first, and down a stair it sinks last.
        const risen = if (rise > 0) @sin(@min(1, part * 1.7) * full_turn / 4) else 1 - @cos(@max(0, part * 1.4 - 0.4) * full_turn / 4);
        const flatness = 1 - 0.6 * @min(1, @abs(rise) / 0.3);
        const lift = std.math.lerp(0.06, 0.24, pace.run) * flatness + @min(0.06, @abs(rise) * 0.3);

        if (foot.waits) foot.at += pace.velocity * splat(dt);
        const way = (goal - foot.at) * splat(nearer);
        // Whoever had to wait is far behind, and still gets there on a way that one can see.
        const is_late = flat(way) > quickest_swing * dt;
        foot.at += if (is_late) way * splat(quickest_swing * dt / flat(way)) else way;
        foot.at[1] = from[1] + rise * risen + lift * @sin(std.math.pow(f32, part, 0.8) * std.math.pi);
        self.raise(foot, body, world, 1 - part, dt);
        const reaches = height_before + quickest_swing * dt;
        const still_rises = foot.at[1] > reaches;
        foot.at[1] = std.math.clamp(foot.at[1], height_before - quickest_fall * dt, reaches);
        foot.yaw = foot.lifted.yaw + shortest(goal_yaw - foot.lifted.yaw) * gone;
        foot.swing = if (is_late) @min(part, waiting) else part;
        foot.edge += (ball - foot.edge) * (1 - @exp(-dt * 20));
        if (part == 1 and !is_late and !still_rises and foot.at[1] < goal[1] + 0.02) foot.land(world, body);
    }

    /// Over an edge the foot goes up quickly, but not at once. Shortly before it stands, less and less of that is left.
    fn raise(self: *const Steps, foot: *Foot, body: *const Body, world: anytype, swing_left: f32, dt: f32) void {
        const missing = @max(0, self.clearHeight(body, world, foot, swing_left) - foot.at[1]);
        foot.raised += (missing - foot.raised) * (1 - @exp(-dt * 20));
        foot.at[1] = @min(foot.at[1] + foot.raised * @min(1, swing_left * 4), body.feet[1] + highestFoot(body));
    }

    /// High enough for what is under the foot, and for what it is about to be over, if that comes sooner than the body rises.
    fn clearHeight(self: *const Steps, body: *const Body, world: anytype, foot: *const Foot, swing_left: f32) f32 {
        const at = foot.at;
        const level = body.feet[1];
        const here = groundNear(world, level, at) orelse return at[1];
        const under_heel = groundNear(world, level, at - math.aim(foot.yaw, 0) * splat(heel)) orelse here;
        var highest_ground = @max(here, under_heel);
        for ([_]f32{ 0.09, 0.18 }) |time| {
            const soon = time * swing_left;
            const ground = groundNear(world, level, at + self.pace.velocity * splat(soon)) orelse continue;
            highest_ground = @max(highest_ground, ground - @max(0, self.rise) * soon);
        }
        return highest_ground + 0.03 * @sin(swing_left * std.math.pi);
    }

    /// Where the foot has to come down so that the body passes over it.
    fn nextPlace(self: *const Steps, body: *const Body, side: Side, world: anytype, swing_left: f32) V3 {
        const pace = self.pace;
        const here = self.home(body, side);
        if (!pace.walks()) return self.besideBody(body, world, here);

        const time_left = swing_left * pace.swingTime();
        const way = pace.velocity * splat(time_left + 0.42 * pace.groundTime());
        const level = body.feet[1] + self.rise * time_left;
        // Down steep stairs steps are shorter, because no leg reaches further.
        for ([_]f32{ 1, 0.75, 0.5, 0.25 }) |part| {
            var place = here + way * splat(part);
            place[1] = switch (lookDown(world, level, place)) {
                .ground => |height| height,
                .wall => continue,
                .hole => level,
            };
            if (isBehind(world, level, body.feet, place)) continue;
            if (place[1] >= level - self.deepest(body)) return besideStairs(world, level, place, self.homeYaw(body, side));
        }
        return self.besideBody(body, world, here);
    }

    /// Whoever stands at an edge brings the feet closer together, before one of them goes down beside it.
    fn besideBody(self: *const Steps, body: *const Body, world: anytype, home_of_foot: V3) V3 {
        for ([_]f32{ 1, 0.65, 0.3 }) |part| {
            var place = body.feet + (home_of_foot - body.feet) * splat(part);
            place[1] = groundUnder(world, body, place) orelse continue;
            if (place[1] >= body.feet[1] - self.deepest(body)) return place;
        }
        return onGround(world, body, home_of_foot);
    }

    /// How far the hips can sink to help a foot to the ground, in metres.
    fn deepest(_: *const Steps, body: *const Body) f32 {
        return limbs.length(body, Side.left.leg()) * body.model.scale * 0.3;
    }

    /// A foot that has reached the ground stays there. The other goes on from where it is.
    fn touchDown(self: *Steps, body: *const Body, world: anytype) void {
        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            const ground = groundUnder(world, body, foot.at) orelse continue;
            if (@abs(foot.at[1] - ground) > 0.1) continue;
            foot.at[1] = ground;
            foot.land(world, body);
        }
    }

    /// In the air the legs come along, one a little in front of the other. Shortly before the ground they stretch toward it.
    fn hang(self: *Steps, body: *const Body, world: anytype, moved: V3, dt: f32) void {
        const is_landing = moved[1] < 0 and groundUnder(world, body, body.feet) != null;
        const high: f32 = if (is_landing) 0 else 1;
        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            const ahead = ry(body.yaw);
            const goal = self.home(body, side) + rotation.turn(ahead, .{ 0, (0.14 + 0.09 * side.sign()) * high, -0.14 * side.sign() });
            foot.at += moved;
            foot.at += (goal - foot.at) * splat(1 - @exp(-dt * 11));
            self.raise(foot, body, world, 0.5, dt);
            foot.yaw = self.homeYaw(body, side);
            foot.lift();
        }
    }

    /// From rung to rung, with the toes a little outward, so that the knees have room beside the ladder.
    fn climb(self: *Steps, body: *const Body, dt: f32) void {
        const on_ladder = body.gait.climb;
        const soon = 1 - @exp(-dt * 20);
        for (sides) |side| {
            const foot = self.feet.getPtr(side);
            foot.at += (on_ladder.footAt(side, body.feet[1], ball) - foot.at) * splat(soon);
            foot.yaw += shortest(on_ladder.ladder.yaw + side.sign() * 0.45 - foot.yaw) * soon;
            foot.slope += -foot.slope * soon;
            foot.lift();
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
    pub fn reach(self: *Steps, body: *Body, dt: f32) void {
        self.sink(body, dt);
        for (sides) |side| {
            self.standOnToes(body, side);
            const foot = self.feet.get(side);
            const aside = shortest(foot.yaw - body.yaw);
            const hip = body.places[body.model.node(side.leg().upper).?].p;
            const ankle_at = body.toModel(self.ankle(body, side));
            const place = if (foot.swing == null) ankle_at else besideHip(body, side, hip, ankle_at);
            limbs.bend(body, side.leg(), .{
                .place = place,
                .turn = mul(ry(aside), rx(foot.pitch + foot.slope)),
                .bends_toward = kneeOf(math.normalize(place - hip), rotation.turn(ry(aside * 0.6), .{ -0.08 * side.sign(), 0, -1 })),
            });
        }
    }

    /// Raises the heel of a standing foot until the leg is long enough. When that does not help, the foot has to come along.
    fn standOnToes(self: *Steps, body: *const Body, side: Side) void {
        const foot = self.feet.getPtr(side);
        const highest_heel = -1.1;
        const longest = limbs.length(body, side.leg()) * 0.995;
        const hip = body.places[body.model.node(side.leg().upper).?].p;
        while (foot.swing == null and math.length(body.toModel(self.ankle(body, side)) - hip) > longest) {
            if (foot.pitch < highest_heel) return foot.lift();
            foot.pitch = @min(0, foot.pitch) - 0.05;
        }
    }

    fn sink(self: *Steps, body: *Body, dt: f32) void {
        var needed: f32 = 0;
        for (sides) |side| {
            const is_on_its_way = (self.feet.get(side).swing orelse 1) < 0.5;
            if (is_on_its_way) continue;
            const hip = body.places[body.model.node(side.leg().upper).?].p;
            const way = hip - body.toModel(self.ankle(body, side));
            const longest = limbs.length(body, side.leg()) * 0.992;
            const aside = @min(math.length(V3{ way[0], 0, way[2] }), longest * 0.8);
            needed = @max(needed, way[1] - @sqrt(longest * longest - aside * aside));
        }
        const goal = @min(needed, self.deepest(body) / body.model.scale);
        self.drop += (goal - self.drop) * (1 - @exp(-dt * 26));
        body.hips[1] -= self.drop;
        body.placeFrom(body.model.node(.hips).?);
    }

    /// A foot whose heel is up stands on its ball, or on the edge of a stair when the ball is past it.
    pub fn ankle(self: *const Steps, body: *const Body, side: Side) V3 {
        const foot = self.feet.get(side);
        const model = body.model;
        const high = model.rest[model.node(side.leg().end).?].p[1] * model.scale;
        const from_edge = rotation.turn(rx(@min(0, foot.pitch)), .{ 0, high, foot.edge });
        const on_slope = rotation.turn(rx(foot.slope), from_edge - V3{ 0, 0, foot.edge });
        return foot.at + rotation.turn(ry(foot.yaw), on_slope);
    }
};

/// Whether something stands on the way there that nobody walks over.
fn isBehind(world: anytype, level: f32, from: V3, place: V3) bool {
    const highest_stair = 0.35;
    for ([_]f32{ 0.25, 0.5, 0.75 }) |part| {
        const is_free = switch (lookDown(world, level, from + (place - from) * splat(part))) {
            .ground => |height| height < @max(level, place[1]) + highest_stair,
            .wall => false,
            .hole => true,
        };
        if (!is_free) return true;
    }
    return false;
}

/// Where a foot stands with all of it beside the next stair: the toes in front of a higher one, or the heel past the one it left.
fn besideStairs(world: anytype, level: f32, place: V3, yaw: f32) V3 {
    const ahead = math.aim(yaw, 0);
    const highest_edge = 0.07;
    const room = 0.03;
    for ([_]f32{ 0.04, 0.08, ball, -heel }) |along| {
        const is_free = switch (lookDown(world, level, place + ahead * splat(along))) {
            .ground => |height| height - place[1] < highest_edge,
            .wall => false,
            .hole => true,
        };
        if (is_free) continue;

        const end: f32 = if (along > 0) ball + room else -heel - room;
        const moved = place + ahead * splat(along - end);
        return .{ moved[0], groundNear(world, level, moved) orelse place[1], moved[2] };
    }
    return place;
}

/// A folded leg still has its calf and its thigh between the ankle and the hip, so the foot of whoever walks low swings around it.
fn besideHip(body: *const Body, side: Side, hip: V3, ankle: V3) V3 {
    const folded = limbs.length(body, side.leg()) * 0.24;
    const way = ankle - hip;
    return if (math.length(way) < folded) hip + math.normalize(way) * splat(folded) else ankle;
}

/// The knee turns with the leg: ahead while that hangs down, and down when the heel comes up behind.
fn kneeOf(leg: V3, ahead: V3) V3 {
    return rotation.turn(rotation.between(.{ 0, -1, 0 }, leg), ahead);
}

/// How far above the ground a foot comes at most, in metres, so that there is room for the bent leg between it and the hip.
fn highestFoot(body: *const Body) f32 {
    const hips = limbs.length(body, Side.left.leg()) + body.gait.bow.hips(body.model)[1];
    return hips * body.model.scale * 0.55;
}

fn onGround(world: anytype, body: *const Body, at: V3) V3 {
    return .{ at[0], groundUnder(world, body, at) orelse body.feet[1], at[2] };
}

/// Nothing over a hole, and nothing inside of a wall.
pub fn groundUnder(world: anytype, body: *const Body, at: V3) ?f32 {
    return groundNear(world, body.feet[1], at);
}

/// Where somebody who stands at that level would find it.
fn groundNear(world: anytype, level: f32, at: V3) ?f32 {
    return switch (lookDown(world, level, at)) {
        .ground => |height| height,
        .wall, .hole => null,
    };
}

const Below = union(enum) { ground: f32, wall, hole };

fn lookDown(world: anytype, level: f32, at: V3) Below {
    const above = V3{ at[0], level + highest, at[2] };
    const far = physics.ray(world, above, .{ 0, -1, 0 }, highest + lowest);
    if (far <= 1e-3) return .wall;
    return if (far < highest + lowest) .{ .ground = above[1] - far } else .hole;
}

/// How far the toes have to point up to lie on the ground. Nothing at the edge of a stair, which is not a slope.
fn slopeAt(world: anytype, body: *const Body, at: V3, yaw: f32) ?f32 {
    const slope = std.math.atan2((groundAhead(world, body, at, yaw, ball) orelse return null) - at[1], ball);
    return if (@abs(slope) < 0.7) slope else null;
}

/// How far the ground goes on in front of the ankle, up to the ball of the foot.
fn edgeAt(world: anytype, body: *const Body, at: V3, yaw: f32) f32 {
    if (slopeAt(world, body, at, yaw) != null) return ball;

    var edge: f32 = 0;
    for ([_]f32{ 0.02, 0.04, 0.06, 0.08, 0.1 }) |ahead| {
        const ground = groundAhead(world, body, at, yaw, ahead) orelse break;
        if (at[1] - ground > 0.05) break;
        edge = ahead;
    }
    return edge;
}

fn groundAhead(world: anytype, body: *const Body, at: V3, yaw: f32, ahead: f32) ?f32 {
    return groundUnder(world, body, at + rotation.turn(ry(yaw), .{ 0, 0, -ahead }));
}

fn flat(way: V3) f32 {
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}
