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

/// How many each lamp remembers.
const directions = shaders.sight_size * shaders.sight_size;

/// A map on the GPU: its triangles to draw, and the tree over them that light travels through.
pub const Mesh = struct {
    /// Lists in the file, which stays in memory.
    parts: []const scene.Part,
    looks: []const shaders.Material,
    /// Where light is measured.
    grid: Grid,

    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    nodes: vk.Buffer(layout.Node),
    triangles: vk.Buffer(layout.Triangle),
    lamps: vk.Buffer(shaders.Lamp),
    /// How far each lamp sees.
    sights: vk.Buffer(f32),

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, file: scene.Map) !Mesh {
        const level = 1;
        const tree: Tree = try .build(gpa, file);
        defer tree.free(gpa);
        const root = tree.nodes[0];
        const lamps = file.list(.lamps);

        return .{
            .parts = file.list(.parts),
            .looks = file.list(.material),
            .grid = .between(root.low, root.high, level),
            .vertices = try .with(gpu, file.list(.vertices)),
            .indices = try .with(gpu, file.list(.indices)),
            .materials = try materialsOf(gpa, gpu, file),
            .nodes = try .with(gpu, tree.nodes),
            .triangles = try .with(gpu, tree.triangles),
            .lamps = try .with(gpu, lamps),
            .sights = try .init(gpu, @max(1, lamps.len * directions), .gpu),
        };
    }

    /// The renderer lists the scans of the world after all that a game could name.
    fn materialsOf(gpa: std.mem.Allocator, gpu: *vk.Gpu, file: scene.Map) !vk.Buffer(shaders.Material) {
        const materials = try gpa.dupe(shaders.Material, file.list(.material));
        defer gpa.free(materials);
        for (materials) |*material| {
            const kind = @backingInt(material.kind);
            if (kind >= shaders.first_scan) material.kind = @fromBackingInt(kind + max_scans);
        }
        return .with(gpu, materials);
    }

    pub fn free(self: Mesh, gpu: *vk.Gpu) void {
        inline for (.{ self.vertices, self.indices, self.materials, self.nodes, self.triangles, self.lamps, self.sights }) |buffer| buffer.free(gpu);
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

    /// Wire fences have holes, so they are left out when only depth is drawn, and cast no shadow yet.
    pub fn draw(self: *const Mesh, commands: c.VkCommandBuffer, fences: enum { with_fences, without_fences }) void {
        device.CmdBindIndexBuffer(commands, self.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
        for (self.parts) |part| {
            const is_fence = self.looks[part.material].kind == .fence;
            if (is_fence and fences == .without_fences) continue;
            // The shader finds the material through the instance number.
            device.CmdDrawIndexed(commands, part.count, 1, part.first, 0, part.material);
        }
    }
};
