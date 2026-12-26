const std = @import("std");
const Vertex = @import("shaders").Vertex;
const parts = @import("people").parts;
const gltf = @import("gltf.zig");
const Skeleton = @import("skeleton.zig").Skeleton;

/// A point names its joints with 8 bits.
const max_joints = 256;

const SeenBy = @FieldType(parts.Piece, "seen_by");

pub const Meshes = struct {
    vertices: std.ArrayList(Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,
    pieces: std.ArrayList(parts.Piece) = .empty,
    joints: std.ArrayList(parts.Joint) = .empty,
    /// Where the points of each mesh went, for the expressions that move them.
    runs: std.ArrayList(Run) = .empty,

    /// `points` is the list in the file that they came from.
    pub const Run = struct { mesh: u32, points: u32, first: u32, count: u32, targets: []const gltf.Target };

    pub fn read(
        arena: std.mem.Allocator,
        scratch: std.mem.Allocator,
        document: gltf.Document,
        version: gltf.Version,
        skeleton: Skeleton,
    ) !Meshes {
        var reading: Reading = .{
            .arena = arena,
            .scratch = scratch,
            .document = document,
            .version = version,
            .skeleton = skeleton,
            .skins = try scratch.alloc(?u32, document.description.skins.len),
        };
        @memset(reading.skins, null);
        for (skeleton.order) |node| try reading.addNode(node);
        return reading.out;
    }
};

const Reading = struct {
    arena: std.mem.Allocator,
    scratch: std.mem.Allocator,
    document: gltf.Document,
    version: gltf.Version,
    skeleton: Skeleton,
    /// The first joint of each skin that was read.
    skins: []?u32,
    out: Meshes = .{},

    const Joints = struct { first: u32, count: u32 };

    fn addNode(self: *Reading, index: u32) !void {
        const node = self.document.description.nodes[index];
        const mesh_index = node.mesh orelse return;
        const mesh = try gltf.at(self.document.description.meshes, mesh_index);
        const joints = if (node.skin) |skin| try self.skinJoints(skin) else try self.ownJoint(index);
        const seen_by = self.seenBy(index, mesh_index);

        const first_run = self.out.runs.items.len;
        for (mesh.primitives) |primitive| {
            if (primitive.mode != gltf.Primitive.triangles) return error.NotTriangles;
            const known = runOf(self.out.runs.items[first_run..], primitive.attributes.POSITION);
            const run = known orelse try self.addRun(primitive, mesh_index, joints);
            try self.addPiece(primitive, run, joints, seen_by);
        }
    }

    fn skinJoints(self: *Reading, index: u32) !Joints {
        const skin = try gltf.at(self.document.description.skins, index);
        if (skin.joints.len > max_joints) return error.TooManyJoints;
        const count: u32 = @intCast(skin.joints.len);
        if (self.skins[index]) |first| return .{ .first = first, .count = count };

        const first: u32 = @intCast(self.out.joints.items.len);
        self.skins[index] = first;
        const inverses = if (skin.inverseBindMatrices) |matrices| try self.document.numbers(f32, 16, self.scratch, matrices) else null;
        for (skin.joints, 0..) |node, i| {
            const inverse = if (inverses) |list| try gltf.at(list, i) else unturned;
            try self.out.joints.append(self.arena, .{ .node = try self.skeleton.place(node), .inverse = inverse });
        }
        return .{ .first = first, .count = count };
    }

    /// A mesh without a skin moves with its node.
    fn ownJoint(self: *Reading, node: u32) !Joints {
        const first: u32 = @intCast(self.out.joints.items.len);
        try self.out.joints.append(self.arena, .{ .node = try self.skeleton.place(node), .inverse = unturned });
        return .{ .first = first, .count = 1 };
    }

    const unturned: [16]f32 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

    /// Pieces of one mesh often share their points.
    fn runOf(runs: []const Meshes.Run, points: u32) ?Meshes.Run {
        for (runs) |run| if (run.points == points) return run;
        return null;
    }

    fn addRun(self: *Reading, primitive: gltf.Primitive, mesh: u32, joints: Joints) !Meshes.Run {
        const attributes = primitive.attributes;
        const positions = try self.document.numbers(f32, 3, self.scratch, attributes.POSITION);
        const normals = try self.optional(f32, 3, attributes.NORMAL, positions.len);
        const uvs = try self.optional(f32, 2, attributes.TEXCOORD_0, positions.len);
        const weights = try self.optional(f32, 4, attributes.WEIGHTS_0, positions.len);
        const bones = try self.optional(u8, 4, attributes.JOINTS_0, positions.len);
        const looks = try self.optional(f32, 4, attributes._LOOK, positions.len);
        const open = try self.optional(f32, 4, attributes._OPEN, positions.len);

        const run: Meshes.Run = .{
            .mesh = mesh,
            .points = attributes.POSITION,
            .first = std.math.cast(u32, self.out.vertices.items.len) orelse return error.TooManyPoints,
            .count = std.math.cast(u32, positions.len) orelse return error.TooManyPoints,
            .targets = primitive.targets,
        };
        for (try self.out.vertices.addManyAsSlice(self.arena, positions.len), positions, 0..) |*vertex, position, i| {
            vertex.* = .{
                .position = position,
                .color = if (looks) |list| inBytes(list[i]) else 0,
                .normal = if (normals) |list| list[i] else .{ 0, 1, 0 },
                .uv = if (uvs) |list| list[i] else .{ 0, 0 },
                .joints = if (bones) |list| list[i] else @splat(0),
                .weights = if (weights) |list| inSteps(list[i]) else .{ 255, 0, 0, 0 },
                .open = if (open) |list| inBytes(list[i]) else 0,
            };
            for (vertex.joints) |joint| if (joint >= joints.count) return error.BrokenFile;
        }
        try self.out.runs.append(self.scratch, run);
        return run;
    }

    fn optional(self: *Reading, comptime Number: type, comptime width: usize, index: ?u32, count: usize) !?[][width]Number {
        const list = try self.document.numbers(Number, width, self.scratch, index orelse return null);
        return if (list.len == count) list else error.BrokenFile;
    }

    /// Four numbers from 0 to 1.
    fn inBytes(shares: [4]f32) u32 {
        const steps = @round(std.math.clamp(@as(@Vector(4, f32), shares), @as(@Vector(4, f32), @splat(0)), @as(@Vector(4, f32), @splat(1))) * @as(@Vector(4, f32), @splat(255)));
        return @bitCast(@as(@Vector(4, u8), @intFromFloat(steps)));
    }

    /// Weights have 255 steps that always add up.
    fn inSteps(weights: [4]f32) [4]u8 {
        const given: @Vector(4, f32) = @max(@as(@Vector(4, f32), weights), @as(@Vector(4, f32), @splat(0)));
        const sum = @reduce(.Add, given);
        if (!(sum > 0 and sum < 1e6)) return .{ 255, 0, 0, 0 };

        const rounded: @Vector(4, i32) = @intFromFloat(@round(given / @as(@Vector(4, f32), @splat(sum)) * @as(@Vector(4, f32), @splat(255))));
        const largest = std.simd.firstIndexOfValue(rounded, @reduce(.Max, rounded)).?;
        var steps: [4]i32 = rounded;
        steps[largest] += 255 - @reduce(.Add, rounded);
        return @as(@Vector(4, u8), @intCast(@as(@Vector(4, i32), steps)));
    }

    fn addPiece(self: *Reading, primitive: gltf.Primitive, run: Meshes.Run, joints: Joints, seen_by: SeenBy) !void {
        const material = primitive.material orelse 0;
        if (material >= self.document.description.materials.len) return error.BrokenFile;

        const first = self.out.indices.items.len;
        if (primitive.indices) |index| {
            const order = try self.document.numbers(u32, 1, self.scratch, index);
            for (try self.out.indices.addManyAsSlice(self.arena, order.len), order) |*out, item| {
                if (item[0] >= run.count) return error.BrokenFile;
                out.* = run.first + item[0];
            }
        } else {
            for (try self.out.indices.addManyAsSlice(self.arena, run.count), run.first..) |*out, vertex| out.* = @intCast(vertex);
        }

        try self.out.pieces.append(self.arena, .{
            .first = std.math.cast(u32, first) orelse return error.TooManyPoints,
            .count = @intCast(self.out.indices.items.len - first),
            .material = material,
            .first_joint = joints.first,
            .seen_by = seen_by,
        });
    }

    fn seenBy(self: *const Reading, node: u32, mesh: u32) SeenBy {
        switch (self.version) {
            .zero => |person| for (person.firstPerson.meshAnnotations) |note| if (note.mesh == mesh) return switch (note.firstPersonFlag) {
                .Auto, .Both => .everyone,
                .ThirdPersonOnly => .others,
                .FirstPersonOnly => .self,
            },
            .one => |person| for (person.firstPerson.meshAnnotations) |note| if (note.node == node) return switch (note.type) {
                .auto, .both => .everyone,
                .thirdPersonOnly => .others,
                .firstPersonOnly => .self,
            },
        }
        return .everyone;
    }
};
