const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const Ball = @import("drawing").Ball;
const max_scans = @import("bridge").max_scans;

/// What one material covers of a shape.
pub const Portion = struct { first: u32, count: u32, material: u32, ball: Ball };

/// All shapes that a game may use, on the GPU.
pub const Shelf = struct {
    /// What there is to draw of each file. Corners and materials are counted through all files.
    shapes: []const []const Portion,
    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    arena: std.heap.ArenaAllocator,

    /// `scans_before` are in the list of all scans before those that these files name.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, files: []const scene.Map, scans_before: usize) !Shelf {
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        var all: Everything = .{ .arena = scratch.allocator(), .scans = scans_before };

        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const shapes = try arena.allocator().alloc([]const Portion, files.len);
        for (files, shapes) |file, *portions| portions.* = try all.add(arena.allocator(), file);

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
    /// How many scans the map and the files so far have named.
    scans: usize,

    fn add(self: *Everything, gpa: std.mem.Allocator, file: scene.Map) ![]const Portion {
        const first_vertex: u32 = @intCast(self.vertices.items.len);
        const first_index: u32 = @intCast(self.indices.items.len);
        const first_material: u32 = @intCast(self.materials.items.len);

        try self.vertices.appendSlice(self.arena, file.list(.vertices));
        for (file.list(.indices)) |index| try self.indices.append(self.arena, first_vertex + index);
        for (file.list(.material)) |material| try self.materials.append(self.arena, .{ .tint = material.tint, .kind = self.kindOf(material.kind) });
        self.scans += file.list(.scans).len;

        const portions = try gpa.alloc(Portion, file.list(.parts).len);
        for (portions, file.list(.parts)) |*portion, part| portion.* = .{
            .first = first_index + part.first,
            .count = part.count,
            .material = first_material + part.material,
            .ball = .around(file.list(.vertices), file.list(.indices)[part.first..][0..part.count]),
        };
        return portions;
    }

    /// The renderer lists the scans of all files after those that a game could name.
    fn kindOf(self: *const Everything, kind: shaders.Surface) shaders.Surface {
        const number = @backingInt(kind);
        if (number < shaders.first_scan) return kind;
        return @fromBackingInt(@intCast(number + max_scans + self.scans));
    }
};
