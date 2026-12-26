//! People whom nothing holds up any more. Physics moves them, from the pose and the speed that they had, until they lie still.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const max_bodies = @import("share.zig").max_bodies;
const solid = @import("solid.zig");
const part_count = solid.part_count;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const mul = rotation.mul;
const back = rotation.back;
const splat = math.splat;

/// How hard a blow of 1 pushes, in newtons.
const blow = 1300;
/// A slower picture shows a slower fall, instead of one that goes wrong.
const longest_step = 1.0 / 30.0;
/// More of them than this are not noticed when they move.
const max_things = 1024;
/// Somebody who was put somewhere else is not that fast.
const fastest = 15;

/// Everybody who falls or lies, in one world, so that they fall over each other.
pub const Pile = struct {
    bodies: World,
    paper: World.Paper,
    /// Other things that moved, as they were in the last picture.
    things: [max_things]physics.TurnedBox = undefined,
    thing_count: usize = 0,

    const World = physics.Bodies(.{ .bodies = max_bodies * part_count, .joints = max_bodies * (part_count - 1), .contacts = 8192 });

    /// It is too large to be anywhere else than in memory of its own.
    pub fn create(gpa: std.mem.Allocator) !*Pile {
        const pile = try gpa.create(Pile);
        pile.bodies = .{};
        pile.thing_count = 0;
        return pile;
    }

    /// Whoever lies on something falls again when it moves.
    pub fn notice(self: *Pile, things: []const physics.TurnedBox) void {
        const now = things[0..@min(things.len, max_things)];
        for (0..@max(now.len, self.thing_count)) |i| {
            const before: ?*const physics.TurnedBox = if (i < self.thing_count) &self.things[i] else null;
            const after: ?*const physics.TurnedBox = if (i < now.len) &now[i] else null;
            if (before != null and after != null and std.meta.eql(before.?.*, after.?.*)) continue;
            for ([_]?*const physics.TurnedBox{ before, after }) |thing| {
                if (thing) |box| self.bodies.wakeBetween(box.low, box.high);
            }
        }
        @memcpy(self.things[0..now.len], now);
        self.thing_count = now.len;
    }

    pub fn step(self: *Pile, world: anytype, seconds: f32) void {
        if (seconds > 0) self.bodies.step(&self.paper, world, @min(seconds, longest_step));
    }
};

/// How fast each part of a body moves, for the moment when it starts to fall.
pub const Motion = struct {
    places: [part_count]V3 = undefined,
    speeds: [part_count]V3 = @splat(@splat(0)),
    has_places: bool = false,

    /// Whoever was not seen before goes as fast as `velocity` says.
    pub fn follow(self: *Motion, body: *const Body, velocity: V3, seconds: f32) void {
        for (solid.bones, &self.places, &self.speeds) |bone, *place, *speed| {
            const now = body.toWorld(body.places[body.model.node(bone).?].p);
            if (!self.has_places) speed.* = velocity else if (seconds > 0) speed.* = (now - place.*) / splat(seconds);
            if (math.length(speed.*) > fastest) speed.* = @splat(0);
            place.* = now;
        }
        self.has_places = true;
    }
};

/// One person in the pile.
pub const Limp = struct {
    ids: [part_count]physics.BodyId,
    /// How each bone is turned, seen from its part.
    grips: [part_count]Q,
    /// Where the hips begin, seen from their part.
    hips: V3,

    /// Goes on from what the last picture showed. Null when there is no place left.
    pub fn begin(pile: *Pile, body: *const Body, world: anytype) ?Limp {
        const model = body.model;
        const parts = solid.partsOf(model);
        var limp: Limp = undefined;

        for (parts, 0..) |part, i| {
            limp.ids[i] = pile.bodies.add(part.body) orelse {
                for (limp.ids[0..i]) |id| pile.bodies.remove(id);
                return null;
            };
            const carried = part.carried orelse continue;
            const has_joint = pile.bodies.join(limp.ids[carried.by], limp.ids[i], carried.hold);
            std.debug.assert(has_joint);
        }

        for (parts, 0..) |part, i| {
            const node = model.node(part.bone).?;
            const bone_rests = model.rest[node];
            const part_rests: Q = part.body.rotation;
            limp.grips[i] = mul(back(part_rests), bone_rests.q);

            const own = pile.bodies.change(limp.ids[i]);
            own.rotation = mul(mul(rotation.ry(body.yaw), body.places[node].q), back(limp.grips[i]));
            const begins = fromPart(part, bone_rests.p * splat(model.scale));
            const joint = limp.beginOf(pile, parts, i, body.toWorld(body.places[node].p));
            own.rotation = besideWalls(world, joint, own.rotation, begins);
            own.position = joint - rotation.turn(own.rotation, begins);
            own.velocity = body.motion.speeds[i];
            if (i == 0) limp.hips = begins;
        }
        return limp;
    }

    /// Where a part begins now: at the joint with what carries it.
    fn beginOf(self: *const Limp, pile: *const Pile, parts: [part_count]solid.Part, i: usize, hips: V3) V3 {
        const carried = parts[i].carried orelse return hips;
        const joint = switch (carried.hold) {
            inline else => |kind| kind.at,
        };
        const carrier = pile.bodies.get(self.ids[carried.by]);
        return @as(V3, carrier.position) + rotation.turn(carrier.rotation, fromPart(parts[carried.by], joint));
    }

    /// Whoever lives may reach through a thin wall. A part that begins to fall there would never come back, so it is turned until it lies
    /// along the wall. In a corner there is more than one.
    fn besideWalls(world: anytype, joint: V3, turned: Q, begins: V3) Q {
        const most_walls = 3;
        const long = math.length(begins) * 2;
        var free = turned;
        for (0..most_walls) |_| {
            const way = -math.normalize(rotation.turn(free, begins));
            const wall = physics.hit(world, joint, way, long) orelse break;
            const along = alongWall(way, wall.out);
            free = mul(rotation.between(way, math.normalize(along + wall.out * splat(0.1))), free);
        }
        return free;
    }

    /// What points straight at the wall hangs down in front of it, and what points straight at the ground lies to any side.
    fn alongWall(way: V3, out: V3) V3 {
        for ([_]V3{ way, .{ 0, -1, 0 }, .{ 1, 0, 0 } }) |wanted| {
            const along = wanted - out * splat(math.dot(wanted, out));
            if (math.length(along) > 0.1) return math.normalize(along);
        }
        unreachable;
    }

    /// A place of the resting pose, seen from the middle of a part.
    fn fromPart(part: solid.Part, place: V3) V3 {
        return rotation.turn(back(part.body.rotation), place - @as(V3, part.body.position));
    }

    pub fn end(self: *const Limp, pile: *Pile) void {
        for (self.ids) |id| pile.bodies.remove(id);
    }

    /// Something pushes the upper body.
    pub fn push(self: *const Limp, pile: *Pile, way: V3, seconds: f32) void {
        const strength = math.length(way) * blow * seconds;
        if (strength < 0.1) return;
        const chest = self.ids[1];
        pile.bodies.hit(chest, pile.bodies.get(chest).position, way, strength);
    }

    /// Turns every bone the way its part is turned. What has no part of its own slowly comes to rest, and fingers stay as they are.
    pub fn pose(self: *const Limp, pile: *const Pile, body: *Body, seconds: f32) void {
        const model = body.model;
        const facing = back(rotation.ry(body.yaw));
        const loosened = 1 - @exp(-seconds * 6);

        for (model.parts.nodes, 0..) |node, n| {
            const bone = model.bone_of[n];
            if (bone == null) {
                body.turns[n] = node.rotation;
            } else if (std.mem.findScalar(Bone, &solid.bones, bone.?)) |i| {
                const turned = mul(mul(facing, pile.bodies.get(self.ids[i]).rotation), self.grips[i]);
                body.turns[n] = mul(back(body.above(n).q), turned);
            } else if (!isFinger(bone.?)) {
                body.turns[n] = rotation.mix(body.turns[n], node.rotation, loosened);
            }
            body.placeNode(n);
            if (bone == .hips) self.placeHips(pile, body, n);
        }
    }

    fn placeHips(self: *const Limp, pile: *const Pile, body: *Body, node: usize) void {
        const part = pile.bodies.get(self.ids[0]);
        const wanted = body.toModel(@as(V3, part.position) + rotation.turn(part.rotation, self.hips));
        body.hips += wanted - body.places[node].p;
        body.placeNode(node);
    }
};

fn isFinger(bone: Bone) bool {
    return @backingInt(bone) >= @backingInt(Bone.leftThumbMetacarpal);
}
