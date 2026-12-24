//! Chains of hair and cloth, and the round things that they do not go through.
const std = @import("std");
const parts = @import("characters").parts;
const gltf = @import("gltf.zig");
const vrm0 = @import("vrm0.zig");
const vrm1 = @import("vrm1.zig");
const Skeleton = @import("skeleton.zig").Skeleton;
const Bumper = parts.Bumper;
const Link = parts.Link;
const Spring = parts.Spring;

pub fn read(
    arena: std.mem.Allocator,
    scratch: std.mem.Allocator,
    document: gltf.Document,
    version: gltf.Version,
    skeleton: Skeleton,
) ![]const Spring {
    return switch (version) {
        .zero => |person| read0(arena, scratch, document, person.secondaryAnimation, skeleton),
        .one => read1(arena, scratch, document.description.extensions.VRMC_springBone, skeleton),
    };
}

fn read0(arena: std.mem.Allocator, scratch: std.mem.Allocator, document: gltf.Document, from: vrm0.Swinging, skeleton: Skeleton) ![]const Spring {
    const groups = try scratch.alloc([]const Bumper, from.colliderGroups.len);
    for (from.colliderGroups, groups) |group, *out| {
        const bumpers = try scratch.alloc(Bumper, group.colliders.len);
        for (group.colliders, bumpers) |collider, *bumper| {
            // Version 0 kept these with z the other way round.
            const middle = [3]f32{ collider.offset.x, collider.offset.y, -collider.offset.z };
            bumper.* = .{ .node = try skeleton.place(group.node), .a = middle, .b = middle, .radius = collider.radius };
        }
        out.* = bumpers;
    }

    var branches: Branches = .{ .arena = arena, .nodes = document.description.nodes, .skeleton = skeleton };
    for (from.boneGroups) |group| {
        branches.bumpers = try joined(arena, groups, group.colliderGroups);
        branches.link = .{
            .node = undefined,
            .stiffness = group.stiffiness,
            .gravity = group.gravityPower,
            .drag = group.dragForce,
            .direction = .{ group.gravityDir.x, group.gravityDir.y, group.gravityDir.z },
            .radius = group.hitRadius,
        };
        for (group.bones) |bone| {
            _ = try skeleton.place(bone);
            try branches.follow(bone);
        }
    }
    return branches.springs.items;
}

/// Version 0 names only where a chain begins. Where it branches, each branch becomes a chain of its own.
const Branches = struct {
    arena: std.mem.Allocator,
    nodes: []const gltf.Node,
    skeleton: Skeleton,
    bumpers: []const Bumper = &.{},
    link: Link = undefined,
    springs: std.ArrayList(Spring) = .empty,

    fn follow(self: *Branches, first: u32) !void {
        var chain: std.ArrayList(Link) = .empty;
        const place = self.springs.items.len;
        try self.springs.append(self.arena, undefined);

        var node = first;
        while (true) {
            var link = self.link;
            link.node = try self.skeleton.place(node);
            try chain.append(self.arena, link);

            const children = self.nodes[node].children;
            if (children.len == 0) break;
            for (children[1..]) |branch| try self.follow(branch);
            node = children[0];
        }
        self.springs.items[place] = .{ .links = chain.items, .bumpers = self.bumpers };
    }
};

fn read1(arena: std.mem.Allocator, scratch: std.mem.Allocator, from: vrm1.Springs, skeleton: Skeleton) ![]const Spring {
    const groups = try scratch.alloc([]const Bumper, from.colliderGroups.len);
    for (from.colliderGroups, groups) |group, *out| {
        const bumpers = try scratch.alloc(Bumper, group.colliders.len);
        for (group.colliders, bumpers) |index, *bumper| {
            const collider = try gltf.at(from.colliders, index);
            const node = try skeleton.place(collider.node);
            if (collider.shape.sphere) |sphere| {
                bumper.* = .{ .node = node, .a = sphere.offset, .b = sphere.offset, .radius = sphere.radius };
            } else if (collider.shape.capsule) |capsule| {
                bumper.* = .{ .node = node, .a = capsule.offset, .b = capsule.tail, .radius = capsule.radius };
            } else return error.UnknownCollider;
        }
        out.* = bumpers;
    }

    const springs = try arena.alloc(Spring, from.springs.len);
    for (from.springs, springs) |spring, *out| {
        const links = try arena.alloc(Link, spring.joints.len);
        for (spring.joints, links) |joint, *link| link.* = .{
            .node = try skeleton.place(joint.node),
            .stiffness = joint.stiffness,
            .gravity = joint.gravityPower,
            .drag = joint.dragForce,
            .direction = joint.gravityDir,
            .radius = joint.hitRadius,
        };
        out.* = .{ .links = links, .bumpers = try joined(arena, groups, spring.colliderGroups) };
    }
    return springs;
}

fn joined(arena: std.mem.Allocator, groups: []const []const Bumper, wanted: []const u32) ![]const Bumper {
    var all: std.ArrayList(Bumper) = .empty;
    for (wanted) |index| try all.appendSlice(arena, try gltf.at(groups, index));
    return all.items;
}
