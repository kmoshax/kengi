//! A character that is ready to move: its parts, and what follows from them.
const std = @import("std");
const parts = @import("parts.zig");
const Eyes = @import("eyes.zig").Eyes;
const shapes = @import("shapes.zig");
const rotation = @import("math").rotation;
const Bone = parts.Bone;
const Parts = parts.Parts;
const Place = rotation.Place;
const V3 = @import("math").V3;

/// How high the shoulders of everybody are, in metres. Heads and hats may be of any size.
const shoulders = 1.42;

const needed = [_]Bone{
    .hips,          .spine,         .head,
    .leftUpperLeg,  .leftLowerLeg,  .leftFoot,
    .rightUpperLeg, .rightLowerLeg, .rightFoot,
    .leftUpperArm,  .leftLowerArm,  .leftHand,
    .rightUpperArm, .rightLowerArm, .rightHand,
};

pub const Model = struct {
    parts: Parts,
    /// Where everything is in the resting pose, already turned to look along -z.
    rest: []const Place,
    bone_of: []const ?Bone,
    tall: f32,
    legs: f32,
    /// Brings all shoulders to the same height.
    scale: f32,
    /// The points that faces can move are all inside this range.
    first_soft: u32,
    soft_count: u32,
    link_count: u32,
    eyes: Eyes,
    /// Between the eyes, from the joint of the head and turned with it.
    sees_from: V3,

    /// Everything it needs lives in `arena`, for as long as the model.
    pub fn init(arena: std.mem.Allocator, from: Parts) !Model {
        if (from.nodes.len > parts.max_nodes) return error.TooManyNodes;
        for (needed) |bone| if (from.bones.get(bone) == null) return error.MissingBone;

        const rest = try restingPlaces(arena, from);
        const tall = tallest(from);
        if (!(tall > 0.2 and tall < 20)) return error.StrangeSize;
        const eyes: Eyes = try .find(arena, from);
        var own = from;
        own.faces = try std.mem.concat(arena, parts.Face, &.{ try shapes.completed(arena, from.faces), &.{narrowPupils(eyes)} });
        if (own.faces.len > parts.max_faces) return error.TooManyFaces;
        const soft = softRange(own.faces);

        return .{
            .parts = own,
            .rest = rest,
            .bone_of = try bonesOfNodes(arena, from),
            .tall = tall,
            .legs = rest[from.bones.get(.leftUpperLeg).?].p[1],
            .scale = shoulders / rest[from.bones.get(.leftUpperArm).?].p[1],
            .first_soft = soft.first,
            .soft_count = soft.count,
            .link_count = linkCount(from.springs),
            .eyes = eyes,
            .sees_from = seesFrom(from, rest, eyes),
        };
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

fn tallest(from: Parts) f32 {
    var top: f32 = 0;
    for (from.vertices) |vertex| top = @max(top, vertex.position[1]);
    return top;
}

fn softRange(faces: []const parts.Face) struct { first: u32, count: u32 } {
    var first: u32 = std.math.maxInt(u32);
    var end: u32 = 0;
    for (faces) |face| for (face.moves) |move| {
        first = @min(first, move.vertex);
        end = @max(end, move.vertex + 1);
    };
    return if (end == 0) .{ .first = 0, .count = 0 } else .{ .first = first, .count = end - first };
}

fn linkCount(springs: []const parts.Spring) u32 {
    var count: usize = 0;
    for (springs) |spring| count += spring.links.len;
    return @intCast(count);
}
