//! What skin is like in different places of a hand: how red and how brown it is, and where its nails, lines, tendons and veins are.
const std = @import("std");
const bones = @import("../bones.zig");
const make_human = @import("../scans/make_human.zig");
const regions = @import("../head/regions.zig");
const vectors = @import("../vectors.zig");
const Joints = bones.Joints;
const Point = vectors.Point;
const Side = bones.Side;
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const dot = vectors.dot;
const smooth = vectors.smooth;
const unit = vectors.unit;

/// Each from 0 to 1.
pub const Marks = struct {
    nail: f64 = 0,
    folded: f64 = 0,
    raised: f64 = 0,
};

pub const Hand = struct {
    bones: bones.Set,
    wrist: V3,
    /// Which way its back looks.
    back: V3,
    fingers: [5]Finger,

    pub fn init(joints: *const Joints, points: []const Point, side: Side) Hand {
        const wrist = joints.at(side.bone("Hand"));
        const index = joints.at(side.bone("IndexProximal"));
        const little = joints.at(side.bone("LittleProximal"));
        const palm = unit(cross(index - wrist, little - wrist));
        const back = if (side == .left) palm else -palm;

        const nails = make_human.nails.get(side);
        var self: Hand = .{ .bones = bones.ofHand(side), .wrist = wrist, .back = back, .fingers = undefined };
        const thumb = bones.partsOf(side, "Thumb");
        const last = joints.at(thumb[2]);
        self.fingers[0] = .init(joints, thumb, last + (last - joints.at(thumb[1])) * all(0.8), back, &nails[0], points);
        inline for (bones.fingers, self.fingers[1..], 0..) |name, *finger, number| {
            finger.* = .init(joints, bones.partsOf(side, name), joints.tips.get(side)[number], back, &nails[number + 1], points);
        }
        return self;
    }

    /// How much of a point belongs to this hand.
    pub fn shareOf(self: *const Hand, holds: *const bones.Four) f64 {
        var share: f64 = 0;
        for (holds.bones, holds.steps) |bone, step| {
            if (self.bones.contains(bone)) share += vectors.float(step) / 255;
        }
        return share;
    }

    pub fn lookAt(self: *const Hand, at: V3, normal: V3) regions.Look {
        const on_back = smooth(-0.3, 0.4, dot(normal, self.fingerAt(at).backAt(at)));
        var knuckle: f64 = 0;
        var tip: f64 = 0;
        for (&self.fingers) |*finger| {
            for (&finger.joints) |*joint| knuckle = @max(knuckle, near(at, joint.at + joint.back * all(0.008), 0.009));
            tip = @max(tip, near(at, finger.tip, 0.010));
        }
        knuckle *= on_back;
        return .{
            .blood = @min(1, 0.75 * knuckle + 0.7 * tip + 0.35 * (1 - on_back)),
            .dark = @min(1, 0.55 * on_back + 0.45 * knuckle),
        };
    }

    pub fn marksAt(self: *const Hand, at: V3, normal: V3) Marks {
        const finger = self.fingerAt(at);
        const nail = finger.nail.at(at, normal);
        return .{
            .nail = nail.plate,
            .folded = @max(nail.edge, finger.foldedAt(at, normal) * (1 - nail.plate)),
            .raised = self.raisedAt(at) * smooth(0.1, 0.6, dot(normal, self.back)),
        };
    }

    fn fingerAt(self: *const Hand, at: V3) *const Finger {
        var nearest = &self.fingers[0];
        for (self.fingers[1..]) |*finger| {
            if (finger.farFrom(at) < nearest.farFrom(at)) nearest = finger;
        }
        return nearest;
    }

    /// Tendons go from the wrist to each knuckle, and veins wind along between them.
    fn raisedAt(self: *const Hand, at: V3) f64 {
        var raised: f64 = 0;
        for (self.fingers[1..], 0..) |*finger, number| {
            const knuckle = finger.joints[0].at;
            const tendon: Cord = .{ .from = self.wrist, .to = knuckle, .above = self.back, .wide = 0.0019 };
            raised = @max(raised, 0.6 * tendon.at(at, 0) * tendon.along(at, 0.3, 0.98));
            if (number == 3) break;

            const between = (knuckle + self.fingers[number + 2].joints[0].at) * all(0.5);
            const vein: Cord = .{ .from = self.wrist, .to = between, .above = self.back, .wide = 0.0014 };
            const winding = 0.0028 * @sin(9 * vein.part(at) + 2 * vectors.float(number));
            raised = @max(raised, 0.7 * vein.at(at, winding) * vein.along(at, 0.05, 0.95));
        }
        return raised;
    }
};

const Finger = struct {
    /// Its three bones begin there.
    joints: [3]Joint,
    tip: V3,
    nail: Nail,

    fn init(joints: *const Joints, parts: [3]bones.Bone, tip: V3, back_of_hand: V3, nail: *const make_human.Nail, points: []const Point) Finger {
        const places = [4]V3{ joints.at(parts[0]), joints.at(parts[1]), joints.at(parts[2]), tip };
        const ahead = unit(tip - places[2]);
        const back = across(vectors.from(points[nail.point]) - places[2], ahead);

        var self: Finger = .{ .joints = undefined, .tip = tip, .nail = .init(nail, points, ahead, back) };
        for (&self.joints, 0..) |*joint, i| {
            const before = if (i == 0) places[0] - (places[1] - places[0]) else places[i - 1];
            const way = unit(unit(places[i] - before) + unit(places[i + 1] - places[i]));
            const is_thumb = parts[0] == .leftThumbMetacarpal or parts[0] == .rightThumbMetacarpal;
            joint.* = .{
                .at = places[i],
                .ahead = way,
                .back = across(if (i == 0 and !is_thumb) back_of_hand else back, way),
                .long = vectors.distance(places[i], places[i + 1]),
                .kind = if (i == 2) .last else if (i == 1) .middle else if (is_thumb) .hidden else .knuckle,
            };
        }
        return self;
    }

    fn farFrom(self: *const Finger, at: V3) f64 {
        var nearest = std.math.inf(f64);
        for (self.joints) |joint| {
            const along = std.math.clamp(dot(at - joint.at, joint.ahead), 0, joint.long);
            nearest = @min(nearest, vectors.distance(at, joint.at + joint.ahead * all(along)));
        }
        return nearest;
    }

    fn backAt(self: *const Finger, at: V3) V3 {
        var nearest = &self.joints[0];
        for (self.joints[1..]) |*joint| {
            if (vectors.distance(at, joint.at) < vectors.distance(at, nearest.at)) nearest = joint;
        }
        return nearest.back;
    }

    fn foldedAt(self: *const Finger, at: V3, normal: V3) f64 {
        var folded: f64 = 0;
        for (&self.joints) |*joint| folded = @max(folded, joint.foldedAt(at, normal));
        return folded;
    }
};

const Joint = struct {
    at: V3,
    ahead: V3,
    back: V3,
    /// The bone that begins here.
    long: f64,
    kind: enum { hidden, knuckle, middle, last },

    /// Where skin is folded so far ahead of a joint, and how deep.
    const Line = struct { ahead: f64, deep: f64 };

    fn foldedAt(self: *const Joint, at: V3, normal: V3) f64 {
        const way = at - self.at;
        const ahead = dot(way, self.ahead);
        const aside = dot(way, cross(self.ahead, self.back));
        if (@abs(ahead) > self.long or @abs(aside) > 0.014) return 0;

        const facing = dot(normal, self.back);
        return @max(
            smooth(0.15, 0.6, facing) * self.onBack(ahead, aside),
            smooth(0.05, -0.4, facing) * self.inside(ahead, aside),
        );
    }

    /// Skin that is too long while the finger is straight. Its lines come together at both sides.
    fn onBack(self: *const Joint, ahead: f64, aside: f64) f64 {
        const lines: []const Line = switch (self.kind) {
            .hidden => return 0,
            .knuckle => &.{ mm(-5, 0.25), mm(-1.5, 0.35), mm(2, 0.3), mm(5.5, 0.2) },
            .middle => &.{ mm(-5.4, 0.5), mm(-3.7, 0.75), mm(-2.1, 1), mm(-0.6, 0.85), mm(1.2, 1), mm(2.9, 0.7), mm(4.9, 0.45) },
            .last => &.{ mm(-2.6, 0.45), mm(-1.1, 0.7), mm(0.5, 0.75), mm(2.1, 0.4) },
        };
        const reach: f64 = if (self.kind == .knuckle) 0.012 else 0.0085;
        const share = aside / reach;
        return deepest(lines, ahead / @max(1 - 0.5 * share * share, 0.4), aside, 0.00038) * smooth(1, 0.6, @abs(share));
    }

    /// Where the finger bends. The first line lies between the knuckle and the next joint, because the palm reaches that far.
    fn inside(self: *const Joint, ahead: f64, aside: f64) f64 {
        const lines: []const Line = switch (self.kind) {
            .hidden => return 0,
            .knuckle => &.{.{ .ahead = 0.48 * self.long, .deep = 0.9 }},
            .middle => &.{ mm(-1.2, 1), mm(1.3, 0.7) },
            .last => &.{mm(-0.4, 0.9)},
        };
        return deepest(lines, ahead, aside, 0.0005);
    }

    fn deepest(lines: []const Line, ahead: f64, aside: f64, wide: f64) f64 {
        var folded: f64 = 0;
        for (lines, 0..) |line, number| {
            const uneven = 0.0003 * @sin(aside * 900 + 2.3 * vectors.float(number));
            folded = @max(folded, line.deep * hill(ahead - line.ahead + uneven, wide));
        }
        return folded;
    }

    fn mm(ahead: f64, deep: f64) Line {
        return .{ .ahead = ahead / 1000, .deep = deep };
    }
};

const Nail = struct {
    middle: V3,
    ahead: V3,
    back: V3,
    long: f64,
    wide: f64,

    const At = struct { plate: f64, edge: f64 };

    fn init(known: *const make_human.Nail, points: []const Point, ahead: V3, back: V3) Nail {
        const aside = cross(ahead, back);
        const middle = vectors.from(points[known.point]) + ahead * all(known.ahead) + aside * all(known.aside);
        return .{ .middle = middle, .ahead = ahead, .back = back, .long = known.long, .wide = known.wide };
    }

    /// Half of `plate` is where it has grown to, and all of it is the pale end that lies on nothing.
    fn at(self: *const Nail, place: V3, normal: V3) At {
        const way = place - self.middle;
        const ahead = dot(way, self.ahead) / (0.5 * self.long);
        const aside = dot(way, cross(self.ahead, self.back)) / (0.5 * self.wide);
        if (@abs(ahead) > 1.5 or @abs(aside) > 1.5 or @abs(dot(way, self.back)) > 0.006) return .{ .plate = 0, .edge = 0 };

        const out = std.math.pow(f64, std.math.pow(f64, @abs(ahead), 2.6) + std.math.pow(f64, @abs(aside), 2.6), 1.0 / 2.6);
        const on_back = smooth(-0.1, 0.2, dot(normal, self.back));
        const plate = smooth(1.03, 0.95, out) * on_back;
        const end = smooth(0.74, 0.82, ahead + 0.12 * aside * aside);
        return .{
            .plate = plate * (0.5 + 0.5 * end),
            .edge = 0.8 * hill(out - 1.05, 0.06) * smooth(0.7, 0.2, ahead) * on_back,
        };
    }
};

/// Something long and thin under the skin.
const Cord = struct {
    from: V3,
    to: V3,
    above: V3,
    wide: f64,

    fn part(self: Cord, place: V3) f64 {
        const way = self.to - self.from;
        return dot(place - self.from, way) / dot(way, way);
    }

    fn along(self: Cord, place: V3, begin: f64, end: f64) f64 {
        const here = self.part(place);
        return smooth(begin, begin + 0.25, here) * smooth(end, end - 0.15, here);
    }

    fn at(self: Cord, place: V3, winding: f64) f64 {
        const aside = unit(cross(self.to - self.from, self.above));
        return hill(dot(place - self.from, aside) - winding, self.wide);
    }
};

/// What is left of `way` at a right angle to `ahead`, with a length of 1.
fn across(way: V3, ahead: V3) V3 {
    return unit(way - ahead * all(dot(way, ahead)));
}

fn near(at: V3, place: V3, size: f64) f64 {
    return hill(vectors.distance(at, place), size);
}

/// 1 at 0, and less the farther away.
fn hill(far: f64, wide: f64) f64 {
    return @exp(-(far / wide) * (far / wide));
}
