const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const Ball = @import("drawing").Ball;
const max_scans = @import("bridge").max_scans;

/// What one material covers of a shape.
pub const Portion = struct { first: u32, count: u32, material: u32, is_clear: bool, ball: Ball };

/// All shapes that a game may use, on the GPU.
pub const Shelf = struct {
    /// What there is to draw of each file. Corners and materials are counted through all files.
    shapes: []const []const Portion,
    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    arena: std.heap.ArenaAllocator,

    /// Each file is one shape, and after them each loose part of the level.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, files: []const scene.Map, level: ?scene.Map, scans_before: usize) !Shelf {
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        var all: Everything = .{ .arena = scratch.allocator(), .scans = 0 };

        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const loose = if (level) |map| map.list(.loose) else &.{};
        const shapes = try arena.allocator().alloc([]const Portion, files.len + loose.len);
        for (files, shapes[0..files.len]) |file, *portions| portions.* = try all.addFile(arena.allocator(), file);
        if (level) |map| try all.addLoose(arena.allocator(), map, scans_before, shapes[files.len..]);

        return .{
            .shapes = shapes,
            .vertices = try .with(gpu, all.vertices.items),
            .indices = try .with(gpu, all.indices.items),
            .materials = try .with(gpu, all.materials.items),
            .arena = arena,
        };
    }

    pub fn free(self: *const Shelf, gpu: *vk.Gpu) void {
        inline for (.{ self.vertices, self.indices, self.materials }) |buffer| buffer.free(gpu);
        self.arena.deinit();
    }
};

/// One file after the other.
const Everything = struct {
    arena: std.mem.Allocator,
    vertices: std.ArrayList(shaders.Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,
    materials: std.ArrayList(shaders.Material) = .empty,
    /// How many scans the files so far have named.
    scans: usize,

    fn addFile(self: *Everything, gpa: std.mem.Allocator, file: scene.Map) ![]const Portion {
        const first_material = try self.addMaterials(file, self.scans);
        self.scans += file.list(.scans).len;
        return self.addParts(gpa, file, file.list(.parts), first_material);
    }

    /// Several of them may look alike.
    fn addLoose(self: *Everything, gpa: std.mem.Allocator, level: scene.Map, scans_before: usize, shapes: [][]const Portion) !void {
        const first_material = try self.addMaterials(level, scans_before);
        const known = try self.arena.alloc(?[]const Portion, level.list(.kinds).len);
        @memset(known, null);

        for (level.list(.loose), shapes) |loose, *portions| {
            const kind = level.list(.kinds)[loose.kind];
            const parts = level.list(.parts)[kind.first..][0..kind.count];
            portions.* = known[loose.kind] orelse try self.addParts(gpa, level, parts, first_material);
            known[loose.kind] = portions.*;
        }
    }

    /// The renderer lists the scans of all files after those that a game could name.
    fn addMaterials(self: *Everything, file: scene.Map, scans_before: usize) !u32 {
        const first = self.materials.items.len;
        for (file.list(.material)) |material| {
            const number = @backingInt(material.kind);
            const kind = if (number < shaders.first_scan) number else number + max_scans + scans_before;
            try self.materials.append(self.arena, .{ .tint = material.tint, .kind = @fromBackingInt(@intCast(kind)) });
        }
        return @intCast(first);
    }

    /// Only the corners between their first and their last one.
    fn addParts(self: *Everything, gpa: std.mem.Allocator, file: scene.Map, parts: []const scene.Part, first_material: u32) ![]const Portion {
        const vertices = file.list(.vertices);
        var first: u32 = @intCast(vertices.len);
        var end: u32 = 0;
        for (parts) |part| for (file.list(.indices)[part.first..][0..part.count]) |corner| {
            first = @min(first, corner);
            end = @max(end, corner + 1);
        };
        const first_vertex: u32 = @intCast(self.vertices.items.len);
        if (first < end) try self.vertices.appendSlice(self.arena, vertices[first..end]);

        const portions = try gpa.alloc(Portion, parts.len);
        for (portions, parts) |*portion, part| {
            const indices = file.list(.indices)[part.first..][0..part.count];
            portion.* = .{
                .first = @intCast(self.indices.items.len),
                .count = part.count,
                .material = first_material + part.material,
                .is_clear = file.list(.material)[part.material].kind == .glass,
                .ball = .around(vertices, indices),
            };
            for (indices) |corner| try self.indices.append(self.arena, first_vertex + corner - first);
        }
        return portions;
    }
};
