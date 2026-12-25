const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const max_scans = @import("bridge").max_scans;
const layout = @import("map").layout;
const Grid = @import("drawing").Grid;
const Range = @import("drawing").Things.Range;
const Clusters = @import("clusters.zig").Clusters;
const Kinds = @import("kinds.zig").Kinds;
const Tree = @import("tree.zig").Tree;

/// In which each lamp remembers how far it sees, four directions in each.
const sight_numbers = shaders.sight_size * shaders.sight_size / 4;

/// Metres from the middle of a lamp to its own edge.
const lamp_radius = 0.05;

/// How a part is drawn. What has holes needs its pictures for that, and through what is clear one sees the rest.
pub const Way = enum { whole, with_holes, clear };

/// A map on the GPU: its triangles to draw, and the tree over them that light travels through.
pub const Mesh = struct {
    gpa: std.mem.Allocator,
    /// Its triangles in groups, and which of them are drawn in each way.
    things: []const shaders.Thing,
    ranges: std.EnumArray(Way, Range),
    /// Where light is measured.
    grid: Grid,

    vertices: vk.Buffer(shaders.Vertex),
    copies: vk.Buffer(layout.Copy),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    nodes: vk.Buffer(layout.Node),
    triangles: vk.Buffer(layout.Triangle),
    /// How far each lamp sees.
    sights: vk.Buffer(u32),
    lamps: []const shaders.Lamp,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, file: scene.Map, scans_before: usize, scans: []const shaders.Scan) !Mesh {
        const level = 1;
        const materials = try materialsOf(gpa, file, scans_before);
        defer gpa.free(materials);
        const ways = try gpa.alloc(Way, materials.len);
        defer gpa.free(ways);
        for (materials, ways) |material, *way| way.* = wayOf(material, scans);

        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const kinds: Kinds = try .read(arena.allocator(), gpa, file);
        const clusters: Clusters = try .cut(arena.allocator(), file, ways, kinds);
        const tree: Tree = try .build(gpa, file, ways, kinds);
        defer tree.free(gpa);
        const root = tree.nodes[0];
        const sights: vk.Buffer(u32) = try .init(gpu, @max(1, file.list(.lamps).len * sight_numbers), .gpu);

        return .{
            .gpa = gpa,
            .things = try gpa.dupe(shaders.Thing, clusters.things),
            .ranges = clusters.ranges,
            .grid = .between(root.low, root.high, level),
            .vertices = try .with(gpu, kinds.vertices),
            .copies = try .with(gpu, try copiesOf(arena.allocator(), file.list(.copies), kinds)),
            .indices = try .with(gpu, clusters.indices),
            .materials = try .with(gpu, materials),
            .nodes = try .with(gpu, tree.nodes),
            .triangles = try .with(gpu, tree.triangles),
            .sights = sights,
            .lamps = try lampsOf(gpa, file.list(.lamps), sights.address),
        };
    }

    /// The map itself, then all that `Clusters` gives a number.
    fn copiesOf(arena: std.mem.Allocator, placed: []const scene.Copy, kinds: Kinds) ![]const layout.Copy {
        var copies: std.ArrayList(layout.Copy) = .empty;
        try copies.append(arena, .{ .position = .{ 0, 0, 0 }, .right = .{ 1, 0, 0 }, .up = .{ 0, 1, 0 }, .back = .{ 0, 0, 1 } });
        for (placed) |copy| {
            if (kinds.all[copy.kind].len == 0) continue;
            try copies.append(arena, .{ .position = copy.position, .right = copy.right, .up = copy.up, .back = copy.back });
        }
        return copies.items;
    }

    /// The renderer lists the scans of the world after all that a game could name.
    fn materialsOf(gpa: std.mem.Allocator, file: scene.Map, scans_before: usize) ![]shaders.Material {
        const materials = try gpa.dupe(shaders.Material, file.list(.material));
        for (materials) |*material| {
            const kind = @backingInt(material.kind);
            if (kind >= shaders.first_scan) material.kind = @fromBackingInt(@intCast(kind + max_scans + scans_before));
        }
        return materials;
    }

    fn wayOf(material: shaders.Material, scans: []const shaders.Scan) Way {
        if (material.kind == .glass) return .clear;
        const kind = @backingInt(material.kind);
        const has_holes = material.kind.hasHoles() or (kind >= shaders.first_scan and scans[kind - shaders.first_scan].has_holes != 0);
        return if (has_holes) .with_holes else .whole;
    }

    fn lampsOf(gpa: std.mem.Allocator, marked: []const scene.Lamp, sights: shaders.At(u32)) ![]const shaders.Lamp {
        const lamps = try gpa.alloc(shaders.Lamp, marked.len);
        for (lamps, marked, 0..) |*lamp, from, number| {
            lamp.* = .{
                .position = from.position,
                .reach = from.reach,
                .color = from.color,
                .radius = lamp_radius,
                .sights = sights.plus(number * sight_numbers),
                .ahead = from.ahead,
                .narrow = from.narrow,
            };
        }
        return lamps;
    }

    pub fn free(self: Mesh, gpu: *vk.Gpu) void {
        self.gpa.free(self.things);
        self.gpa.free(self.lamps);
        inline for (.{ self.vertices, self.copies, self.indices, self.materials, self.nodes, self.triangles, self.sights }) |buffer| buffer.free(gpu);
    }

    /// Tells the shaders where it is.
    pub fn describe(self: *const Mesh) layout.Map {
        return .{
            .vertices = self.vertices.address,
            .copies = self.copies.address,
            .materials = self.materials.address,
            .nodes = self.nodes.address,
            .triangles = self.triangles.address,
        };
    }
};
