//! What of a person is solid, how heavy it is, and how far each joint bends. It follows from the resting pose, so it fits everybody.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Bone = @import("parts.zig").Bone;
const Model = @import("model.zig").Model;
const gait = @import("gait.zig");
const Side = @import("steps.zig").Side;
const limbs = @import("limbs.zig");
const rotation = math.rotation;
const V3 = math.V3;
const splat = math.splat;

/// The bones that have a solid part, in the order of `partsOf`.
pub const bones = [_]Bone{
    .hips,          .spine,         .head,
    .leftUpperArm,  .leftLowerArm,  .leftHand,
    .leftUpperLeg,  .leftLowerLeg,  .leftFoot,
    .rightUpperArm, .rightLowerArm, .rightHand,
    .rightUpperLeg, .rightLowerLeg, .rightFoot,
};
pub const part_count = bones.len;

/// One part, in the resting pose, in metres from the feet. It turns with its bone, and hangs at the beginning of it.
pub const Part = struct {
    bone: Bone,
    body: physics.Body,
    /// The number of the part that carries it, and how. The hips come first, and nothing carries them.
    carried: ?struct { by: usize, hold: physics.Hold } = null,
};

const down: V3 = .{ 0, -1, 0 };
const up: V3 = .{ 0, 1, 0 };
const ahead: V3 = .{ 0, 0, -1 };
const behind: V3 = .{ 0, 0, 1 };

pub fn partsOf(model: *const Model) [part_count]Part {
    var builder: Builder = .{ .model = model };
    const hips = builder.addHips();
    const chest = builder.addChest(hips);
    builder.addHead(chest);
    for (std.enums.values(Side)) |side| {
        builder.addArm(chest, gait.armOf(side).limb);
        builder.addLeg(hips, side.leg());
    }
    for (builder.parts, bones) |part, bone| std.debug.assert(part.bone == bone);
    return builder.parts;
}

const Builder = struct {
    model: *const Model,
    parts: [part_count]Part = undefined,
    count: usize = 0,

    fn add(self: *Builder, part: Part) usize {
        self.parts[self.count] = part;
        self.count += 1;
        return self.count - 1;
    }

    /// Where a bone begins.
    fn at(self: *const Builder, bone: Bone) V3 {
        return self.model.rest[self.model.node(bone).?].p * splat(self.model.scale);
    }

    fn addHips(self: *Builder) usize {
        const wide = self.at(.rightUpperLeg)[0] - self.at(.leftUpperLeg)[0];
        const middle = (self.at(.rightUpperLeg) + self.at(.leftUpperLeg)) * splat(0.5);
        return self.add(.{ .bone = .hips, .body = box(middle + V3{ 0, 0.04, 0 }, .{ @abs(wide) + 0.13, 0.2, 0.18 }, 16) });
    }

    fn addChest(self: *Builder, hips: usize) usize {
        const from = self.at(.spine);
        const shoulders = (self.at(.rightUpperArm) + self.at(.leftUpperArm)) * splat(0.5);
        const wide = @abs(self.at(.rightUpperArm)[0] - self.at(.leftUpperArm)[0]);
        const tall = shoulders[1] - from[1];
        const chest = self.model.chest;
        return self.add(.{
            .bone = .spine,
            .body = box(.{ 0, from[1] + tall * 0.55, (chest.front + chest.back) * 0.5 }, .{ wide * 0.95, tall * 0.9, chest.back - chest.front }, 24),
            .carried = .{ .by = hips, .hold = ball(from, up, .{ 0, 1, -0.3 }, 40, 35) },
        });
    }

    fn addHead(self: *Builder, chest: usize) void {
        const from = self.at(.head);
        const radius = 0.1;
        _ = self.add(.{
            .bone = .head,
            .body = capsule(from + V3{ 0, 0.03, -0.01 }, from + V3{ 0, 0.2, -0.01 }, radius, 5),
            .carried = .{ .by = chest, .hold = ball(from, up, up, 40, 50) },
        });
    }

    fn addArm(self: *Builder, chest: usize, arm: limbs.Limb) void {
        const shoulder = self.at(arm.upper);
        const elbow = self.at(arm.lower);
        const wrist = self.at(arm.end);
        const along = math.normalize(elbow - shoulder);
        const outward: V3 = .{ std.math.sign(along[0]), 0, 0 };

        const upper = self.add(.{
            .bone = arm.upper,
            .body = capsule(shoulder, elbow, 0.042, 2.2),
            .carried = .{ .by = chest, .hold = ball(shoulder, along, outward * splat(0.8) + V3{ 0, -0.5, -0.6 }, 85, 80) },
        });
        const lower = self.add(.{
            .bone = arm.lower,
            .body = capsule(elbow, wrist, 0.035, 1.4),
            .carried = .{ .by = upper, .hold = hinge(elbow, along, ahead) },
        });
        _ = self.add(.{
            .bone = arm.end,
            .body = capsule(wrist, wrist + along * splat(0.14), 0.03, 0.6),
            .carried = .{ .by = lower, .hold = ball(wrist, along, along, 50, 40) },
        });
    }

    fn addLeg(self: *Builder, hips: usize, leg: limbs.Limb) void {
        const hip = self.at(leg.upper);
        const knee = self.at(leg.lower);
        const ankle = self.at(leg.end);
        const outward: V3 = .{ std.math.sign(hip[0]), 0, 0 };

        const upper = self.add(.{
            .bone = leg.upper,
            .body = capsule(hip, knee, 0.065, 7.5),
            .carried = .{ .by = hips, .hold = ball(hip, down, outward * splat(0.1) + V3{ 0, -1, -0.7 }, 48, 35) },
        });
        const lower = self.add(.{
            .bone = leg.lower,
            .body = capsule(knee, ankle, 0.048, 3.6),
            .carried = .{ .by = upper, .hold = hinge(knee, math.normalize(ankle - knee), behind) },
        });
        _ = self.add(.{
            .bone = leg.end,
            .body = box(.{ ankle[0], ankle[1] * 0.5, ankle[2] - 0.06 }, .{ 0.085, ankle[1] * 0.9, 0.23 }, 1.1),
            .carried = .{ .by = lower, .hold = ball(ankle, down, down, 35, 15) },
        });
    }
};

fn box(middle: V3, size: V3, mass: f32) physics.Body {
    return .{ .form = .box(size), .mass = mass, .position = middle };
}

/// Round at both ends, from one joint to the next.
fn capsule(from: V3, to: V3, radius: f32, mass: f32) physics.Body {
    return .{
        .form = .capsule(radius, math.length(to - from)),
        .mass = mass,
        .position = (from + to) * splat(0.5),
        .rotation = rotation.between(up, math.normalize(to - from)),
    };
}

/// Angles are in degrees.
fn ball(at: V3, along: V3, middle: V3, cone: f32, twist: f32) physics.Hold {
    return .{ .ball = .{
        .at = at,
        .along = along,
        .middle = middle,
        .cone = std.math.degreesToRadians(cone),
        .twist = std.math.degreesToRadians(twist),
    } };
}

/// An elbow or a knee: what goes on `along` can only bend toward `toward`.
fn hinge(at: V3, along: V3, toward: V3) physics.Hold {
    return .{ .hinge = .{
        .at = at,
        .axis = math.normalize(math.cross(along, toward)),
        .least = std.math.degreesToRadians(-2),
        .greatest = std.math.degreesToRadians(140),
    } };
}
