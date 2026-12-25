//! A hand that closes around something long: the palm lies on it, and each bone of a finger bends until it touches.
const std = @import("std");
const math = @import("math");
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const Side = @import("steps.zig").Side;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const splat = math.splat;

/// How thick half of a palm and half of a finger are, in metres.
const palm = 0.014;
const finger = 0.008;
/// What is held lies on the palm so far from the wrist, as a part of the way to the knuckles.
const on_palm = 0.85;
/// How far each bone of a finger bends from the one before it.
const most_bent = [3]f32{ 1.5, 1.8, 1.2 };

/// All in the space of the model.
pub const Grasp = struct {
    side: Side,
    /// The middle of what is held, its direction, and half of how thick it is.
    middle: V3,
    along: V3,
    radius: f32,
    /// Where straight fingers would point, where the palm faces, and where the side with the thumb is.
    fingers: V3,
    facing: V3,
    thumb: V3,
    /// Where the first finger points, if it does not close.
    points_at: ?V3 = null,
    /// How each bone of the thumb lies: toward where the fingers point, the palm faces, and its own side.
    thumb_ways: ThumbWays,
    /// Metres of the world in the space of the model.
    metre: f32,

    pub const ThumbWays = [3]V3;

    /// `facing` is at a right angle to `along`. With no `tilt` the fingers go straight across, and else a little ahead.
    pub fn init(side: Side, middle: V3, along: V3, radius: f32, facing: V3, tilt: f32, thumb_ways: ThumbWays, metre: f32) Grasp {
        const across = if (side == .right) math.cross(facing, along) else math.cross(along, facing);
        return .{
            .side = side,
            .middle = middle,
            .along = along,
            .radius = radius,
            .fingers = across * splat(@cos(tilt)) + along * splat(@sin(tilt)),
            .facing = facing,
            .thumb = along * splat(@cos(tilt)) - across * splat(@sin(tilt)),
            .thumb_ways = thumb_ways,
            .metre = metre,
        };
    }

    /// How the hand is turned from arms out and palms down.
    pub fn turn(self: Grasp) Q {
        return rotation.ofAxes(self.fingers * splat(-self.side.sign()), -self.facing, -self.thumb);
    }

    pub fn wrist(self: Grasp, body: *const Body) V3 {
        const rest = body.model.rest;
        const hand = body.model.node(self.boneOf(.hand)).?;
        const knuckle = body.model.node(self.boneOf(.{ .finger = .{ 1, 0 } })) orelse hand;
        const to_knuckles = math.length(rest[knuckle].p - rest[hand].p);
        return self.middle - self.fingers * splat(to_knuckles * on_palm) - self.facing * splat(self.radius + palm * self.metre);
    }

    /// After the hand has come to its place.
    pub fn close(self: Grasp, body: *Body, amount: f32) void {
        for (0..4) |number| self.closeFinger(body, @intCast(number), amount);
        self.closeThumb(body, amount);
        body.placeFrom(body.model.node(self.boneOf(.hand)).?);
    }

    fn closeFinger(self: Grasp, body: *Body, number: u8, amount: f32) void {
        const knuckle = body.places[body.model.node(self.boneOf(.{ .finger = .{ number, 0 } })) orelse return].p;
        if (number == 0) if (self.points_at) |place| return self.pointFinger(body, knuckle, place, amount);

        // The finger moves in a plane, which cuts what is held a little aslant.
        const aslant = math.dot(self.along, self.thumb);
        const middle = self.middle + self.along * splat(math.dot(knuckle - self.middle, self.thumb) / aslant);
        const radius = self.radius * (1 + 1 / aslant) * 0.5 + finger * self.metre;

        var at = knuckle;
        var angle: f32 = 0;
        for (most_bent, 0..) |most, part| {
            const bone = self.boneOf(.{ .finger = .{ number, @intCast(part) } });
            angle += math.clamp(touching(self.inPlane(middle - at), radius) - angle, 0, most);
            const way = self.fingers * splat(@cos(angle)) + self.facing * splat(@sin(angle));
            at += way * splat(aim(body, bone, part == 2, way, amount) orelse return);
        }
    }

    /// It reaches the place a little bent, as a finger that rests on something.
    fn pointFinger(self: Grasp, body: *Body, knuckle: V3, place: V3, amount: f32) void {
        const bends = [_]f32{ -0.35, 0.25, 0.7 };
        const way = math.normalize(place - knuckle);
        const inside = math.normalize(self.facing - way * splat(math.dot(self.facing, way)));
        for (bends, 0..) |bend, part| {
            const bone = self.boneOf(.{ .finger = .{ 0, @intCast(part) } });
            _ = aim(body, bone, part == 2, way * splat(@cos(bend)) + inside * splat(@sin(bend)), amount) orelse return;
        }
    }

    /// The thumb comes from the other side, and lies across what is held.
    fn closeThumb(self: Grasp, body: *Body, amount: f32) void {
        for (self.thumb_ways, 0..) |way, part| {
            const wanted = self.fingers * splat(way[0]) + self.facing * splat(way[1]) + self.thumb * splat(way[2]);
            _ = aim(body, self.boneOf(.{ .thumb = @intCast(part) }), part == 2, math.normalize(wanted), amount) orelse return;
        }
    }

    fn inPlane(self: Grasp, way: V3) [2]f32 {
        return .{ math.dot(way, self.fingers), math.dot(way, self.facing) };
    }

    const Part = union(enum) { hand, thumb: u8, finger: [2]u8 };

    fn boneOf(self: Grasp, part: Part) Bone {
        const hand: Bone, const thumb: Bone = if (self.side == .left) .{ .leftHand, .leftThumbMetacarpal } else .{ .rightHand, .rightThumbMetacarpal };
        const further: u8 = switch (part) {
            .hand => return hand,
            .thumb => |bone| bone,
            .finger => |finger_bone| 3 + finger_bone[0] * 3 + finger_bone[1],
        };
        return @fromBackingInt(@intCast(@backingInt(thumb) + further));
    }
};

/// The direction in which a line passes something round, whose middle is there, so that it just touches.
fn touching(middle: [2]f32, radius: f32) f32 {
    const far = @sqrt(middle[0] * middle[0] + middle[1] * middle[1]);
    const toward = std.math.atan2(middle[1], middle[0]);
    // What is held is always further around the curl, never behind it.
    const ahead = if (toward < -std.math.pi / 2.0) toward + 2 * std.math.pi else toward;
    return ahead - std.math.asin(@min(radius / @max(far, 1e-6), 1));
}

/// Points a bone of a hand somewhere, and tells how long it is. Nothing when there is no such bone.
fn aim(body: *Body, bone: Bone, is_last: bool, way: V3, amount: f32) ?f32 {
    const model = body.model;
    const node = model.node(bone) orelse return null;
    // The last bone goes on like the one before it.
    const from = if (is_last) model.node(neighbour(bone, -1)) orelse return null else node;
    const to = if (is_last) node else model.node(neighbour(bone, 1)) orelse return null;
    const resting = model.rest[to].p - model.rest[from].p;

    body.placeNode(node);
    const now = body.places[node].q;
    const along = rotation.turn(rotation.mul(now, rotation.back(model.rest[node].q)), resting);
    const turned = rotation.mul(rotation.between(math.normalize(along), way), now);
    body.turns[node] = rotation.mix(body.turns[node], rotation.mul(rotation.back(body.above(node).q), turned), amount);
    body.placeNode(node);
    return math.length(resting);
}

fn neighbour(bone: Bone, by: i8) Bone {
    return @fromBackingInt(@intCast(@as(i16, @backingInt(bone)) + by));
}
