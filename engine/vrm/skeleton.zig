//! Nodes in an order where parents come before their children, and which of them are the bones of a person.
const std = @import("std");
const parts = @import("characters").parts;
const gltf = @import("gltf.zig");
const vrm1 = @import("vrm1.zig");
const Bone = parts.Bone;

pub const Skeleton = struct {
    nodes: []const parts.Node,
    bones: std.EnumArray(Bone, ?u16),
    /// Where each node of the file went.
    places: []const ?u16,
    /// Which node of the file each one was.
    order: []const u32,

    pub fn read(arena: std.mem.Allocator, scratch: std.mem.Allocator, document: gltf.Document, version: gltf.Version) !Skeleton {
        var sorting: Sorting = try .init(scratch, document.description.nodes);
        try sorting.addAll();
        const order = sorting.order.items;

        const nodes = try arena.alloc(parts.Node, order.len);
        for (order, nodes) |index, *node| {
            const from = document.description.nodes[index];
            if (from.matrix != null) return error.NodeWithMatrix;
            node.* = .{
                .parent = if (sorting.parents[index]) |parent| sorting.places[parent].? else null,
                .position = from.translation,
                .rotation = from.rotation,
                .scale = from.scale,
            };
        }

        var self: Skeleton = .{ .nodes = nodes, .bones = .initFill(null), .places = sorting.places, .order = order };
        try self.findBones(version);
        return self;
    }

    pub fn place(self: Skeleton, node: u32) !u16 {
        return try gltf.at(self.places, node) orelse error.BrokenFile;
    }

    fn findBones(self: *Skeleton, version: gltf.Version) !void {
        switch (version) {
            .zero => |person| for (person.humanoid.humanBones) |human| {
                const bone = boneOfVersion0(human.bone) orelse continue;
                self.bones.set(bone, try self.place(human.node));
            },
            .one => |person| {
                var humans = person.humanoid.humanBones.map.iterator();
                while (humans.next()) |human| {
                    const bone = std.meta.stringToEnum(Bone, human.key_ptr.*) orelse continue;
                    self.bones.set(bone, try self.place(human.value_ptr.node));
                }
            },
        }
    }

    /// Version 0 counted the thumb one bone further out.
    fn boneOfVersion0(name: []const u8) ?Bone {
        const thumbs: std.StaticStringMap(Bone) = .initComptime(.{
            .{ "leftThumbProximal", .leftThumbMetacarpal },
            .{ "leftThumbIntermediate", .leftThumbProximal },
            .{ "rightThumbProximal", .rightThumbMetacarpal },
            .{ "rightThumbIntermediate", .rightThumbProximal },
        });
        return thumbs.get(name) orelse std.meta.stringToEnum(Bone, name);
    }

    pub fn followers(self: Skeleton, arena: std.mem.Allocator, document: gltf.Document) ![]const parts.Follower {
        var list: std.ArrayList(parts.Follower) = .empty;
        for (self.order, 0..) |index, node| {
            const extension = document.description.nodes[index].extensions.VRMC_node_constraint orelse continue;
            const constraint = extension.constraint;

            if (constraint.roll) |roll| {
                try list.append(arena, .{
                    .node = @intCast(node),
                    .source = try self.place(roll.source),
                    .weight = roll.weight,
                    .how = .{ .roll = switch (roll.rollAxis) {
                        .X => .x,
                        .Y => .y,
                        .Z => .z,
                    } },
                });
            } else if (constraint.aim) |aim| {
                try list.append(arena, .{
                    .node = @intCast(node),
                    .source = try self.place(aim.source),
                    .weight = aim.weight,
                    .how = aimAlong(aim.aimAxis),
                });
            } else if (constraint.rotation) |copy| {
                try list.append(arena, .{
                    .node = @intCast(node),
                    .source = try self.place(copy.source),
                    .weight = copy.weight,
                    .how = .copy,
                });
            }
        }
        return list.items;
    }

    fn aimAlong(axis: vrm1.NodeConstraint.AimAxis) parts.How {
        return switch (axis) {
            .PositiveX => .{ .aim = .{ .axis = .x, .backwards = false } },
            .NegativeX => .{ .aim = .{ .axis = .x, .backwards = true } },
            .PositiveY => .{ .aim = .{ .axis = .y, .backwards = false } },
            .NegativeY => .{ .aim = .{ .axis = .y, .backwards = true } },
            .PositiveZ => .{ .aim = .{ .axis = .z, .backwards = false } },
            .NegativeZ => .{ .aim = .{ .axis = .z, .backwards = true } },
        };
    }
};

const Sorting = struct {
    nodes: []const gltf.Node,
    parents: []?u32,
    places: []?u16,
    order: std.ArrayList(u32),

    fn init(scratch: std.mem.Allocator, nodes: []const gltf.Node) !Sorting {
        if (nodes.len > parts.max_nodes) return error.TooManyNodes;

        const parents = try scratch.alloc(?u32, nodes.len);
        const places = try scratch.alloc(?u16, nodes.len);
        @memset(parents, null);
        @memset(places, null);
        for (nodes, 0..) |node, index| for (node.children) |child| {
            if (child >= nodes.len or parents[child] != null) return error.BrokenFile;
            parents[child] = @intCast(index);
        };
        return .{ .nodes = nodes, .parents = parents, .places = places, .order = try .initCapacity(scratch, nodes.len) };
    }

    fn addAll(self: *Sorting) !void {
        for (self.parents, 0..) |parent, index| {
            if (parent == null) self.add(@intCast(index));
        }
        const all_hang_on_a_root = self.order.items.len == self.nodes.len;
        if (!all_hang_on_a_root) return error.BrokenFile;
    }

    fn add(self: *Sorting, index: u32) void {
        self.places[index] = @intCast(self.order.items.len);
        self.order.appendAssumeCapacity(index);
        for (self.nodes[index].children) |child| self.add(child);
    }
};
