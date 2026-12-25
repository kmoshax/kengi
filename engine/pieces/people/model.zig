//! A character that is ready to move: its parts, and what follows from them.
const std = @import("std");
const hot = @import("hot");
const parts = @import("parts.zig");
const Eyes = @import("eyes.zig").Eyes;
const Level = @import("levels.zig").Level;
const leveled = @import("levels.zig").leveled;
const Wet = @import("layout.zig").Wet;
const shapes = @import("shapes.zig");
const rotation = @import("math").rotation;
const Bone = parts.Bone;
const Parts = parts.Parts;
const Place = rotation.Place;
const V3 = @import("math").V3;
const length = @import("math").length;

/// How high the shoulders of everybody are, in metres. Heads and hats may be of any size.
const shoulders = 1.42;

/// So far, in metres, a face, an outline or the width of a hair moves a point beyond where the bones hold it.
const most_moved = 0.05;

const needed = [_]Bone{
    .hips,          .spine,         .head,
    .leftUpperLeg,  .leftLowerLeg,  .leftFoot,
    .rightUpperLeg, .rightLowerLeg, .rightFoot,
    .leftUpperArm,  .leftLowerArm,  .leftHand,
    .rightUpperArm, .rightLowerArm, .rightHand,
};

pub const Mistake = std.mem.Allocator.Error || error{ TooManyNodes, MissingBone, StrangeSize, TooManyFaces, TooManyPoints };

pub const Model = struct {
    parts: Parts,
    /// Where everything is in the resting pose, already turned to look along -z.
    rest: []const Place,
    bone_of: []const ?Bone,
    tall: f32,
    legs: f32,
    /// Brings all shoulders to the same height.
    scale: f32,
    /// No point is farther than this from what holds it, in metres.
    reach: f32,
    chest: Depth,
    /// The first has everything, and each other one fewer triangles than the one before it.
    levels: []const Level,
    /// All that is left of the first one where only the arms are drawn.
    arms: Level,
    /// The corners of the eyes of all levels.
    wet: []const Wet,
    /// The points begin here that are elsewhere for each of the people who can wear this body, and then those that faces can move.
    first_own: u32,
    first_soft: u32,
    link_count: u32,
    /// Between the eyes, from the joint of the head and turned with it.
    sees_from: V3,

    /// Everything it needs lives in `arena`, for as long as the model.
    pub const init = hot.function("Model.init", initNow);

    fn initNow(arena: std.mem.Allocator, gpa: std.mem.Allocator, from: Parts) Mistake!Model {
        if (from.nodes.len > parts.max_nodes) return error.TooManyNodes;
        for (needed) |bone| if (from.bones.get(bone) == null) return error.MissingBone;

        const rest = try restingPlaces(arena, from);
        const tall = tallest(from);
        if (!(tall > 0.2 and tall < 20)) return error.StrangeSize;
        const eyes: Eyes = try .find(arena, from);
        var own = from;
        own.faces = try std.mem.concat(arena, parts.Face, &.{ try shapes.completed(arena, from.faces), &.{narrowPupils(eyes)} });
        if (own.faces.len > parts.max_faces) return error.TooManyFaces;
        const scale = shoulders / rest[from.bones.get(.leftUpperArm).?].p[1];
        const all = try leveled(arena, gpa, own, eyes.wet);

        return .{
            .parts = all.parts,
            .rest = rest,
            .bone_of = try bonesOfNodes(arena, from),
            .tall = tall,
            .legs = rest[from.bones.get(.leftUpperLeg).?].p[1],
            .scale = scale,
            .reach = reachOf(from, rest) * scale + most_moved,
            .chest = depthOfChest(from, rest, scale),
            .levels = all.levels,
            .arms = all.arms,
            .wet = all.wet,
            .first_own = all.first_own,
            .first_soft = all.first_soft,
            .link_count = linkCount(from.springs),
            .sees_from = seesFrom(from, rest, eyes),
        };
    }

    /// Where a pixel shows at least so many metres, nobody can see the mistakes of this level.
    pub fn pixelFor(self: *const Model, level: usize) f32 {
        const smallest_seen = 0.5;
        return self.levels[level].off * self.scale / smallest_seen;
    }

    /// The number of the last level that is good enough where a pixel shows so many metres.
    pub fn levelFor(self: *const Model, pixel: f32) usize {
        var chosen: usize = 0;
        for (0..self.levels.len) |level| {
            if (self.pixelFor(level) <= pixel) chosen = level;
        }
        return chosen;
    }

    /// The number of somebody among those who can wear this body. After the last one comes the first again.
    pub fn somebody(self: *const Model, wanted: u32) ?usize {
        const people = self.parts.people;
        return if (people.len > 0) wanted % people.len else null;
    }

    pub fn node(self: *const Model, bone: Bone) ?u16 {
        return self.parts.bones.get(bone);
    }

    /// Where the parent of a node is, or the ground that the character stands on.
    pub fn above(self: *const Model, places: []const Place, of: parts.Node) Place {
        return aboveIn(self.parts, places, of);
    }
};

fn narrowPupils(eyes: Eyes) parts.Face {
    return .{ .expression = .narrow, .moves = eyes.narrow, .changes = &.{}, .all_or_nothing = false, .takes = .{} };
}

fn seesFrom(from: Parts, rest: []const Place, eyes: Eyes) V3 {
    const head = rest[from.bones.get(.head).?];
    const usual: V3 = .{ 0, 0.06, -0.08 };
    const away = if (eyes.middle) |middle| rotation.turn(standing(from).q, middle) - head.p else usual;
    return rotation.turn(rotation.back(head.q), away);
}

fn aboveIn(from: Parts, places: []const Place, of: parts.Node) Place {
    return if (of.parent) |parent| places[parent] else standing(from);
}

/// Turns whoever stands in the file so that they look along -z.
fn standing(from: Parts) Place {
    return switch (from.looks_along) {
        .minus_z => .{},
        .plus_z => .{ .q = .{ 0, 1, 0, 0 } },
    };
}

fn restingPlaces(arena: std.mem.Allocator, from: Parts) ![]const Place {
    const rest = try arena.alloc(Place, from.nodes.len);
    for (from.nodes, rest) |node, *place| {
        place.* = rotation.join(aboveIn(from, rest, node), .{ .q = node.rotation, .p = node.position, .s = node.scale });
    }
    return rest;
}

fn bonesOfNodes(arena: std.mem.Allocator, from: Parts) ![]const ?Bone {
    const bones = try arena.alloc(?Bone, from.nodes.len);
    @memset(bones, null);
    for (std.enums.values(Bone)) |bone| {
        if (from.bones.get(bone)) |node| bones[node] = bone;
    }
    return bones;
}

/// However the bones turn, a point stays this near to them: as far as it rests from each, mixed by how much each one pulls.
fn reachOf(from: Parts, rest: []const Place) f32 {
    var reach: f32 = 0;
    for (from.pieces) |piece| for (from.indices[piece.first..][0..piece.count]) |index| {
        const vertex = from.vertices[index];
        var far: f32 = 0;
        for (vertex.joints, vertex.weights) |number, weight| {
            if (weight == 0) continue;
            const joint = from.joints[piece.first_joint + number];
            far += length(inJoint(joint, vertex.position) * rest[joint.node].s) * @as(f32, @floatFromInt(weight)) / 255;
        }
        reach = @max(reach, far);
    };
    return reach;
}

/// From the front of the chest to the back of all that it carries, in the resting pose, in metres.
pub const Depth = struct { front: f32, back: f32 };

fn depthOfChest(from: Parts, rest: []const Place, scale: f32) Depth {
    const middle = rest[from.bones.get(.spine).?].p[2];
    var depth: Depth = .{ .front = middle, .back = middle };

    for (from.pieces) |piece| for (from.indices[piece.first..][0..piece.count]) |index| {
        const vertex = from.vertices[index];
        for (vertex.joints, vertex.weights) |number, weight| {
            if (weight < 128) continue;
            const joint = from.joints[piece.first_joint + number];
            if (!isChest(from, joint.node)) continue;

            const place = rest[joint.node];
            const z = place.p[2] + rotation.turn(place.q, inJoint(joint, vertex.position) * place.s)[2];
            depth = .{ .front = @min(depth.front, z), .back = @max(depth.back, z) };
        }
    };
    return .{ .front = depth.front * scale, .back = depth.back * scale };
}

fn isChest(from: Parts, node: u16) bool {
    for ([_]Bone{ .spine, .chest, .upperChest }) |bone| if (from.bones.get(bone) == node) return true;
    return false;
}

fn inJoint(joint: parts.Joint, position: V3) V3 {
    var out: V3 = joint.inverse[12..15].*;
    inline for (0..3) |axis| out += @as(V3, joint.inverse[axis * 4 ..][0..3].*) * @as(V3, @splat(position[axis]));
    return out;
}

fn tallest(from: Parts) f32 {
    var top: f32 = 0;
    for (from.vertices) |vertex| top = @max(top, vertex.position[1]);
    return top;
}

fn linkCount(springs: []const parts.Spring) u32 {
    var count: usize = 0;
    for (springs) |spring| count += spring.links.len;
    return @intCast(count);
}
