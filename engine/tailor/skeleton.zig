//! The bones of somebody. They rest standing with the arms out and the palms down, as VRM wants it, while the skin may have been made
//! around arms that hang and fingers that are bent: each bone knows how it lay in the skin.
const std = @import("std");
const bones = @import("bones.zig");
const vectors = @import("vectors.zig");
const Bone = bones.Bone;
const Joints = bones.Joints;
const Side = bones.Side;
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const distance = vectors.distance;
const dot = vectors.dot;
const unit = vectors.unit;

/// Which way x, y and z of a bone point.
const Turn = [3]V3;
const unturned: Turn = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };

pub const Rest = struct {
    bone: Bone,
    parent: ?Bone,
    at: V3,
    /// Where it lay in the skin, and how.
    in_skin: V3,
    turn: Turn,

    /// What brings a point from the skin into the space of the bone, column by column.
    pub fn inverse(self: Rest) [16]f32 {
        var columns: [16]f32 = @splat(0);
        for (self.turn, 0..) |axis, row| {
            for (0..3) |column| columns[column * 4 + row] = @floatCast(@as([3]f64, axis)[column]);
            columns[12 + row] = @floatCast(-dot(axis, self.in_skin));
        }
        columns[15] = 1;
        return columns;
    }
};

pub const Skeleton = struct {
    /// Parents come before their children.
    rests: [count]Rest,

    /// All that VRM knows but the jaw, which the shapes of a face move.
    pub const count = std.enums.values(Bone).len - 1;

    pub fn init(joints: *const Joints) Skeleton {
        var laying: Laying = .{ .joints = joints };
        const middle = [_]Bone{ .hips, .spine, .chest, .upperChest, .neck, .head };
        for (middle, 0..) |bone, i| laying.lay(bone, if (i == 0) null else middle[i - 1], joints.at(bone), unturned);
        for (bones.sides) |side| laying.lay(side.bone("Eye"), .head, joints.at(side.bone("Eye")), unturned);
        for (bones.sides) |side| {
            laying.layLeg(side);
            laying.layArm(side);
        }
        std.debug.assert(laying.used == count);
        return .{ .rests = laying.rests };
    }

    pub fn number(self: *const Skeleton, bone: Bone) u8 {
        for (self.rests, 0..) |rest, i| if (rest.bone == bone) return @intCast(i);
        unreachable;
    }
};

const Laying = struct {
    joints: *const Joints,
    rests: [Skeleton.count]Rest = undefined,
    used: usize = 0,

    fn lay(self: *Laying, bone: Bone, parent: ?Bone, at: V3, turn: Turn) void {
        self.rests[self.used] = .{ .bone = bone, .parent = parent, .at = at, .in_skin = self.joints.at(bone), .turn = turn };
        self.used += 1;
    }

    fn layLeg(self: *Laying, side: Side) void {
        const upper, const lower, const foot, const toes = .{ side.bone("UpperLeg"), side.bone("LowerLeg"), side.bone("Foot"), side.bone("Toes") };
        const hip, const knee, const ankle, const ball = .{ self.joints.at(upper), self.joints.at(lower), self.joints.at(foot), self.joints.at(toes) };

        const resting_knee = hip - V3{ 0, distance(knee, hip), 0 };
        const resting_ankle: V3 = .{ resting_knee[0], ankle[1], resting_knee[2] };
        self.lay(upper, .hips, hip, legTurn(unit(knee - hip)));
        self.lay(lower, upper, resting_knee, legTurn(unit(ankle - knee)));
        self.lay(foot, lower, resting_ankle, unturned);
        self.lay(toes, foot, resting_ankle + (ball - ankle), unturned);
    }

    fn layArm(self: *Laying, side: Side) void {
        const shoulder, const elbow, const wrist = .{ self.joints.at(side.bone("UpperArm")), self.joints.at(side.bone("LowerArm")), self.joints.at(side.bone("Hand")) };
        const out: Outward = .{ .sign = if (side == .left) 1 else -1 };

        // An elbow bends forward around an axis that points up while the arms are out.
        const upper = unit(elbow - shoulder);
        const lower = unit(wrist - elbow);
        const hinge = unit(cross(upper, lower)) * all(-out.sign);
        const resting_elbow = shoulder + out.far(distance(elbow, shoulder));
        const resting_wrist = resting_elbow + out.far(distance(wrist, elbow));

        self.lay(side.bone("Shoulder"), .upperChest, self.joints.at(side.bone("Shoulder")), unturned);
        self.lay(side.bone("UpperArm"), side.bone("Shoulder"), shoulder, out.along(upper, hinge));
        self.lay(side.bone("LowerArm"), side.bone("UpperArm"), resting_elbow, out.along(lower, hinge));

        // The first finger is in front while the palm is down.
        const ahead = self.joints.at(side.bone("IndexProximal")) - self.joints.at(side.bone("LittleProximal"));
        const way = unit(self.joints.at(side.bone("MiddleProximal")) - wrist);
        const hand: Hand = .{ .at = wrist, .resting = resting_wrist, .turn = out.along(way, cross(ahead, way) * all(out.sign)) };
        self.lay(side.bone("Hand"), side.bone("LowerArm"), resting_wrist, hand.turn);

        inline for (bones.thumb_parts, 0..) |part, i| {
            const bone = side.bone("Thumb" ++ part);
            const parent = side.bone(if (i == 0) "Hand" else "Thumb" ++ bones.thumb_parts[i - 1]);
            self.lay(bone, parent, hand.restOf(self.joints.at(bone)), hand.turn);
        }
        inline for (bones.fingers, 0..) |finger, number_of_finger| self.layFinger(side, finger, self.joints.tips.get(side)[number_of_finger], hand, out);
    }

    fn layFinger(self: *Laying, side: Side, comptime finger: []const u8, tip: V3, hand: Hand, out: Outward) void {
        var resting = hand.restOf(self.joints.at(side.bone(finger ++ "Proximal")));
        inline for (bones.finger_parts, 0..) |part, i| {
            const bone = side.bone(finger ++ part);
            const parent = side.bone(if (i == 0) "Hand" else finger ++ bones.finger_parts[i - 1]);
            const here = self.joints.at(bone);
            const next = if (i + 1 == bones.finger_parts.len) tip else self.joints.at(side.bone(finger ++ bones.finger_parts[i + 1]));

            self.lay(bone, parent, resting, out.along(unit(next - here), hand.turn[1]));
            resting += out.far(distance(next, here));
        }
    }
};

/// Which way an arm points: along x for the left one, and the other way for the right one.
const Outward = struct {
    sign: f64,

    fn far(self: Outward, long: f64) V3 {
        return .{ self.sign * long, 0, 0 };
    }

    fn along(self: Outward, way: V3, up: V3) Turn {
        return turnTo(way * all(self.sign), up);
    }
};

const Hand = struct {
    at: V3,
    resting: V3,
    turn: Turn,

    /// Where something in the skin of a hand is while that rests.
    fn restOf(self: Hand, place: V3) V3 {
        const way = place - self.at;
        return self.resting + V3{ dot(self.turn[0], way), dot(self.turn[1], way), dot(self.turn[2], way) };
    }
};

/// x along `x`, and y as near to `up` as that allows.
fn turnTo(x: V3, up: V3) Turn {
    const y = unit(up - x * all(dot(up, x)));
    return .{ x, y, cross(x, y) };
}

/// A leg points down, and its knee ahead.
fn legTurn(down: V3) Turn {
    const y = -down;
    const x = unit(cross(y, .{ 0, 0, 1 }));
    return .{ x, y, cross(x, y) };
}
