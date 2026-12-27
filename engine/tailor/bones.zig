//! Which bones there are, and how much each of them holds something.
const std = @import("std");
const vectors = @import("vectors.zig");
const V3 = vectors.V3;

pub const Bone = @import("people").parts.Bone;

pub const Side = enum {
    left,
    right,

    /// The bone of this side that is called like this without it.
    pub fn bone(self: Side, comptime name: []const u8) Bone {
        return switch (self) {
            inline else => |side| @field(Bone, @tagName(side) ++ name),
        };
    }
};
pub const sides = [_]Side{ .left, .right };

pub const fingers = [_][]const u8{ "Index", "Middle", "Ring", "Little" };
pub const finger_parts = [_][]const u8{ "Proximal", "Intermediate", "Distal" };
pub const thumb_parts = [_][]const u8{ "Metacarpal", "Proximal", "Distal" };

/// The three bones of a finger, or of the thumb.
pub fn partsOf(side: Side, comptime finger: []const u8) [3]Bone {
    const names = comptime if (std.mem.eql(u8, finger, "Thumb")) thumb_parts else finger_parts;
    return .{ side.bone(finger ++ names[0]), side.bone(finger ++ names[1]), side.bone(finger ++ names[2]) };
}

/// Where each bone begins, and where the fingers end.
pub const Joints = struct {
    begins: std.EnumArray(Bone, V3),
    tips: std.EnumArray(Side, [fingers.len]V3),

    pub fn at(self: *const Joints, bone: Bone) V3 {
        return self.begins.get(bone);
    }

    pub fn raise(self: *Joints, by: f64) void {
        const step: V3 = .{ 0, by, 0 };
        for (&self.begins.values) |*place| place.* += step;
        for (&self.tips.values) |*hand| for (hand) |*place| {
            place.* += step;
        };
    }
};

/// How much each bone holds a point.
pub const Holds = std.EnumArray(Bone, f32);

pub const nobody: Holds = .initFill(0);

/// This bone alone holds it.
pub fn heldBy(bone: Bone) Holds {
    var holds = nobody;
    holds.set(bone, 1);
    return holds;
}

pub fn mixed(holds: []const *const Holds, shares: []const f64) Holds {
    var sum: [nobody.values.len]f64 = @splat(0);
    for (holds, shares) |some, share| {
        for (&sum, some.values) |*value, more| value.* += more * share;
    }
    var mix: Holds = undefined;
    for (&mix.values, sum) |*value, all| value.* = @floatCast(all);
    return mix;
}

pub const Set = std.EnumSet(Bone);

pub fn ofArm(side: Side) Set {
    return ofSide(side).intersectWith(comptime named(&(.{"Arm"} ++ hand_words)));
}

pub fn ofLeg(side: Side) Set {
    return ofSide(side).intersectWith(comptime named(&(.{"Leg"} ++ foot_words)));
}

pub fn ofHand(side: Side) Set {
    return ofSide(side).intersectWith(comptime named(&hand_words));
}

/// What moves when a hand or a foot bends.
pub const beyond_limbs = named(&(hand_words ++ foot_words));

const hand_words = [_][]const u8{ "Hand", "Thumb" } ++ fingers;
const foot_words = [_][]const u8{ "Foot", "Toes" };

fn ofSide(side: Side) Set {
    return switch (side) {
        inline else => |known| comptime named(&.{@tagName(known)}),
    };
}

/// All bones that have one of these words in their name.
fn named(comptime words: []const []const u8) Set {
    @setEvalBranchQuota(100_000);
    var set: Set = .empty;
    for (std.enums.values(Bone)) |bone| for (words) |word| {
        if (std.mem.find(u8, @tagName(bone), word) != null) set.insert(bone);
    };
    return set;
}

/// Joints and weights as a file has them: the four that hold most, in 255 steps that always add up.
pub const Four = struct {
    bones: [4]Bone,
    steps: [4]u8,

    pub fn of(holds: Holds) Four {
        var four: Four = .{ .bones = @splat(.hips), .steps = @splat(0) };
        var shares: [4]f64 = @splat(0);
        for (std.enums.values(Bone)) |bone| {
            const share = holds.get(bone);
            const place = for (shares, 0..) |known, i| {
                if (share > known) break i;
            } else continue;
            @memmove(shares[place + 1 ..], shares[place..3]);
            @memmove(four.bones[place + 1 ..], four.bones[place..3]);
            shares[place] = share;
            four.bones[place] = bone;
        }

        const sum = shares[0] + shares[1] + shares[2] + shares[3];
        var left: u8 = 255;
        for (four.steps[1..], shares[1..]) |*step, share| {
            step.* = @intFromFloat(@round(share / sum * 255));
            left -= step.*;
        }
        four.steps[0] = left;
        return four;
    }
};
