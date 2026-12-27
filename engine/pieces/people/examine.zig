//! Looks at a body the way a person would, and tells what cannot be: feet that slide, limbs in walls, sudden jumps.
//! Only the finished bones count, not what was planned for them.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Watch = @import("watch").Watch;
const Fault = @import("watch").Fault;
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const DrawBody = @import("share.zig").DrawBody;
const Side = @import("steps.zig").Side;
const gait = @import("gait.zig");
const steps = @import("steps.zig");
const rotation = math.rotation;
const V3 = math.V3;
const splat = math.splat;

/// From between the ears of somebody to where neither the head nor a helmet can be any more.
const widest_head = 0.18;
/// A picture that took longer says nothing about how something moves.
const longest_picture = 0.05;
/// In metres per second, for the hips of somebody who falls from the sky, and for every other bone against them.
const fastest_fall = 65;
const fastest_limb = 15;
/// How far stairs go up in one metre.
const steepest_stairs = 1.5;
/// How fast a single one carries somebody up or down who hardly moves, in metres per second.
const fastest_step = 2.5;

/// How fast a bone may move against the rest of the body, in metres per second. Feet on the ground are free of the body, so they count by
/// themselves.
const Mover = struct { bone: Bone, what: []const u8, fastest: f32, is_free: bool = false };
const movers = [_]Mover{
    .{ .bone = .hips, .what = "the hips jump", .fastest = 4 },
    .{ .bone = .head, .what = "the head jumps", .fastest = 6 },
    .{ .bone = .leftHand, .what = "a hand jumps", .fastest = 10 },
    .{ .bone = .rightHand, .what = "a hand jumps", .fastest = 10 },
    .{ .bone = .leftFoot, .what = "a foot jumps", .fastest = 24, .is_free = true },
    .{ .bone = .rightFoot, .what = "a foot jumps", .fastest = 24, .is_free = true },
};

pub const Examination = struct {
    /// Where things were in the last picture. Nothing for somebody who just appeared.
    last: ?struct { feet: V3, bones: [movers.len]V3, places: [movers.len]V3 } = null,

    pub fn look(self: *Examination, body: *const Body, wanted: DrawBody, world: anytype, watch: *Watch, dt: f32, eye: V3) void {
        const examiner: Examiner = .{ .body = body, .look = wanted, .watch = watch };
        if (!examiner.hasPlaces()) return;
        if (wanted.only_arms) {
            for (std.enums.values(Side)) |side| examiner.grip(side);
            return;
        }
        const head = body.middleOfHead();
        examiner.tell("the picture is taken inside a head", widest_head - math.length(head - eye), 0, head);
        self.compareWithLast(examiner, dt);

        if (body.limp != null) return examiner.fallen(world);
        // What they sit in is around them, and says itself where their feet are.
        if (wanted.sits) {
            for (std.enums.values(Side)) |side| examiner.grip(side);
            return;
        }
        examiner.eyes();
        for (std.enums.values(Side)) |side| {
            examiner.foot(world, side);
            examiner.knee(side);
            examiner.hand(world, side);
        }
    }

    fn compareWithLast(self: *Examination, examiner: Examiner, dt: f32) void {
        const body = examiner.body;
        var bones: [movers.len]V3 = undefined;
        var places: [movers.len]V3 = undefined;
        for (movers, &bones, &places) |mover, *bone, *place| {
            place.* = examiner.bone(mover.bone);
            bone.* = if (mover.is_free) place.* else body.places[body.model.node(mover.bone).?].p * splat(body.model.scale);
        }
        defer self.last = .{ .feet = body.feet, .bones = bones, .places = places };

        const last = self.last orelse return;
        const can_tell = dt > 0 and dt < longest_picture;
        if (!can_tell) return;

        if (body.limp != null) {
            comptime std.debug.assert(movers[0].bone == .hips);
            const fallen = places[0] - last.places[0];
            examiner.tell("a falling body jumps", math.length(fallen) - fastest_fall * dt, 0.06, examiner.bone(.hips));
            for (movers[1..], places[1..], last.places[1..]) |mover, now, before| {
                examiner.tell("a falling body jumps", math.length(now - before - fallen) - fastest_limb * dt, 0.06, examiner.bone(mover.bone));
            }
            return;
        }

        var strayed = body.feet - last.feet - @as(V3, examiner.look.velocity) * splat(dt);
        const is_carried_by_stairs = examiner.look.grounded;
        if (is_carried_by_stairs) {
            const along = math.length(V3{ examiner.look.velocity[0], 0, examiner.look.velocity[2] });
            const by_stairs = (along * steepest_stairs + fastest_step) * dt;
            strayed[1] = @max(0, @abs(body.feet[1] - last.feet[1]) - by_stairs);
        }
        examiner.tell("a body does not move as fast as it says", math.length(strayed), 0.12, body.feet);
        for (movers, bones, last.bones) |mover, now, before| {
            const hangs = mover.is_free and !examiner.look.grounded;
            const carried = if (hangs) body.feet - last.feet else splat(0);
            const jumped = math.length(now - before - carried) - mover.fastest * dt;
            examiner.tell(mover.what, jumped, 0.06, examiner.bone(mover.bone));
        }
    }
};

/// The bones as lines, from the hips to all ends, between joints that every person has.
const Bones = struct {
    examiner: Examiner,
    chain: usize = 0,
    joint: usize = 0,

    const chains = [_][]const Bone{
        &.{ .hips, .spine, .head },
        &.{ .spine, .leftUpperArm, .leftLowerArm, .leftHand },
        &.{ .spine, .rightUpperArm, .rightLowerArm, .rightHand },
        &.{ .hips, .leftUpperLeg, .leftLowerLeg, .leftFoot },
        &.{ .hips, .rightUpperLeg, .rightLowerLeg, .rightFoot },
    };

    fn next(self: *Bones) ?[2]V3 {
        if (self.joint + 1 == chains[self.chain].len) {
            self.chain += 1;
            self.joint = 0;
        }
        if (self.chain == chains.len) return null;

        defer self.joint += 1;
        const chain = chains[self.chain];
        return .{ self.examiner.bone(chain[self.joint]), self.examiner.bone(chain[self.joint + 1]) };
    }
};

/// One body in one picture.
const Examiner = struct {
    body: *const Body,
    look: DrawBody,
    watch: *Watch,

    fn tell(self: Examiner, what: []const u8, amount: f32, limit: f32, at: V3) void {
        const seen = self.watch.look(.{ .what = what, .amount = amount, .limit = limit, .at = at, .who = self.look.key });
        if (seen) |fault| self.sketch(fault);
    }

    fn sketch(self: Examiner, fault: *Fault) void {
        var each: Bones = .{ .examiner = self };
        while (each.next()) |line| fault.line(line[0], line[1]);
    }

    fn bone(self: Examiner, which: Bone) V3 {
        return self.body.toWorld(self.body.places[self.body.model.node(which).?].p);
    }

    fn hasPlaces(self: Examiner) bool {
        const nowhere = for (self.body.places[0..self.body.model.parts.nodes.len]) |place| {
            if (!std.math.isFinite(math.length(place.p))) break true;
        } else false;
        self.tell("a body is nowhere", if (nowhere) 1 else 0, 0, self.look.feet);
        return !nowhere;
    }

    /// No joint is behind a wall, seen from the one before it.
    fn fallen(self: Examiner, world: anytype) void {
        var each: Bones = .{ .examiner = self };
        var wall: ?Face = null;
        while (each.next()) |line| {
            const from, const to = line;
            const next = Face.between(world, from, to);
            const is_inside = each.joint > 1 and next != null and next.?.isAt(from);
            if (!is_inside) wall = next;
            self.tell("a fallen body goes through a wall", if (wall) |face| face.depthOf(to) else 0, 0.1, to);
        }
    }

    /// Where a way goes into something solid.
    const Face = struct {
        at: V3,
        out: V3,

        fn between(world: anytype, from: V3, to: V3) ?Face {
            const way = math.normalize(to - from);
            const hit = physics.hit(world, from, way, math.length(to - from)) orelse return null;
            return .{ .at = from + way * splat(hit.distance), .out = hit.out };
        }

        fn isAt(self: Face, place: V3) bool {
            return @reduce(.And, self.at == place);
        }

        fn depthOf(self: Face, place: V3) f32 {
            return @max(0, math.dot(self.at - place, self.out));
        }
    };

    fn foot(self: Examiner, world: anytype, side: Side) void {
        const body = self.body;
        const ankle = self.bone(side.leg().end);
        const stands = self.look.grounded and !self.look.climbs and body.gait.steps.feet.get(side).swing == null;
        if (stands) self.tell("a standing foot is not where it was put down", math.length(ankle - body.gait.steps.ankle(body, side)), 0.06, ankle);

        const node = body.model.node(side.leg().end).?;
        const rest = body.model.rest[node];
        const turn = rotation.mul(rotation.mul(rotation.ry(body.yaw), body.places[node].q), rotation.back(rest.q));
        const high = rest.p[1] * body.model.scale;

        var gap: f32 = std.math.inf(f32);
        var is_over_ground = true;
        // Some of them may be past the edge of a stair, but not all.
        for ([_]f32{ steps.heel, 0, -0.03, -0.06, -0.09, -steps.ball }) |along| {
            const point = ankle + rotation.turn(turn, .{ 0, -high, along });
            const ground = steps.groundUnder(world, body, point) orelse {
                is_over_ground = false;
                continue;
            };
            gap = @min(gap, point[1] - ground);
            self.tell("a foot is inside the ground", @min(ground - point[1], self.besides(world, point)), 0.05, point);
        }
        if (stands and is_over_ground) self.tell("a standing foot is above the ground", gap, 0.06, ankle);
    }

    /// How far a point is behind the side of something, seen from the middle of the body.
    fn besides(self: Examiner, world: anytype, point: V3) f32 {
        const feet = self.body.feet;
        // A ray along the ground would meet the ground itself.
        const height = @max(point[1], feet[1] + 0.03);
        const beside: V3 = .{ point[0], height, point[2] };
        const face = Face.between(world, .{ feet[0], height, feet[2] }, beside) orelse return 0;
        return face.depthOf(beside);
    }

    /// Bullets hit whatever is where the game says, so a body that is taller could be seen where nobody can hit it.
    fn eyes(self: Examiner) void {
        const body = self.body;
        if (self.look.eyes == 0 or !self.look.grounded or self.look.climbs or !body.gait.bow.isThere(body.model, self.look)) return;
        const seen = body.eyes();
        self.tell("the eyes are higher or lower than the game says", @abs(seen[1] - self.look.feet[1] - self.look.eyes), 0.25, seen);
    }

    fn knee(self: Examiner, side: Side) void {
        const leg = side.leg();
        const middle = (self.bone(leg.upper) + self.bone(leg.end)) * splat(0.5);
        const toes = math.aim(self.body.gait.steps.feet.get(side).yaw, 0);
        const bent_back = -math.dot(self.bone(leg.lower) - middle, toes);
        self.tell("a knee bends the wrong way", bent_back, 0.04, self.bone(leg.lower));
    }

    fn hand(self: Examiner, world: anytype, side: Side) void {
        const at = self.bone(gait.armOf(side).limb.end);
        const wall = Face.between(world, self.bone(.chest), at);
        // Whoever leans against a wall presses the hands flat, which nobody can do here yet.
        self.tell("a hand is inside a wall", if (wall) |face| face.depthOf(at) else 0, 0.1, at);

        self.grip(side);
    }

    fn grip(self: Examiner, side: Side) void {
        const body = self.body;
        const at = self.bone(gait.armOf(side).limb.end);
        if (!gait.isHolding(self.look, side) or body.gait.holding.get(side) < 0.99) return;
        const wanted = body.toWorld((if (self.look.only_arms) body.gait.graspOf(body, side) else body.gait.graspWithin(body, side)).wrist(body));
        self.tell("a hand does not reach what it holds", math.length(at - wanted), 0.05, at);
    }
};
