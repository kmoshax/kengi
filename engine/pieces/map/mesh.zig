const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const max_scans = @import("bridge").max_scans;
const layout = @import("map").layout;
const Grid = @import("drawing").Grid;
const Tree = @import("tree.zig").Tree;
const c = vk.c;
const device = vk.device;

/// In which each lamp remembers how far it sees, four directions in each.
const sight_numbers = shaders.sight_size * shaders.sight_size / 4;

/// Metres from the middle of a lamp to its own edge.
const lamp_radius = 0.05;

/// How a part is drawn. What has holes needs its pictures for that, and through what is clear one sees the rest.
pub const Way = enum { whole, with_holes, clear };

/// A map on the GPU: its triangles to draw, and the tree over them that light travels through.
pub const Mesh = struct {
    gpa: std.mem.Allocator,
    /// Lists in the file, which stays in memory.
    parts: []const scene.Part,
    /// For each material.
    ways: []const Way,
    /// Where light is measured.
    grid: Grid,

    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    nodes: vk.Buffer(layout.Node),
    triangles: vk.Buffer(layout.Triangle),
    /// How far each lamp sees.
    sights: vk.Buffer(u32),
    lamps: []const shaders.Lamp,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, file: scene.Map, scans: []const shaders.Scan) !Mesh {
        const level = 1;
        const materials = try materialsOf(gpa, file);
        defer gpa.free(materials);
        const ways = try gpa.alloc(Way, materials.len);
        errdefer gpa.free(ways);
        for (materials, ways) |material, *way| way.* = wayOf(material, scans);

        const tree: Tree = try .build(gpa, file, ways);
        defer tree.free(gpa);
        const root = tree.nodes[0];
        const sights: vk.Buffer(u32) = try .init(gpu, @max(1, file.list(.lamps).len * sight_numbers), .gpu);

        return .{
            .gpa = gpa,
            .parts = file.list(.parts),
            .ways = ways,
            .grid = .between(root.low, root.high, level),
            .vertices = try .with(gpu, file.list(.vertices)),
            .indices = try .with(gpu, file.list(.indices)),
            .materials = try .with(gpu, materials),
            .nodes = try .with(gpu, tree.nodes),
            .triangles = try .with(gpu, tree.triangles),
            .sights = sights,
            .lamps = try lampsOf(gpa, file.list(.lamps), sights.address),
        };
    }

    /// The renderer lists the scans of the world after all that a game could name.
    fn materialsOf(gpa: std.mem.Allocator, file: scene.Map) ![]shaders.Material {
        const materials = try gpa.dupe(shaders.Material, file.list(.material));
        for (materials) |*material| {
            const kind = @backingInt(material.kind);
            if (kind >= shaders.first_scan) material.kind = @fromBackingInt(kind + max_scans);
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
        self.gpa.free(self.ways);
        self.gpa.free(self.lamps);
        inline for (.{ self.vertices, self.indices, self.materials, self.nodes, self.triangles, self.sights }) |buffer| buffer.free(gpu);
    }

    /// Tells the shaders where it is.
    pub fn describe(self: *const Mesh) layout.Map {
        return .{
            .vertices = self.vertices.address,
            .materials = self.materials.address,
            .nodes = self.nodes.address,
            .triangles = self.triangles.address,
        };
    }

    pub fn draw(self: *const Mesh, commands: c.VkCommandBuffer, way: Way) void {
        device.CmdBindIndexBuffer(commands, self.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
        for (self.parts) |part| {
            if (self.ways[part.material] != way) continue;
            // The shader finds the material through the instance number.
            device.CmdDrawIndexed(commands, part.count, 1, part.first, 0, part.material);
        }
    }
};
