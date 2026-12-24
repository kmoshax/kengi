//! A map on the GPU: its triangles to draw, and the tree over them that light travels through.
const std = @import("std");
const gpu = @import("shaders");
const pack = @import("scene");
const vk = @import("vulkan");
const Tree = @import("tree.zig").Tree;
const Grid = @import("view.zig").Grid;
const c = vk.c;
const dev = &vk.dev;

pub const Map = struct {
    /// Lists in the file, which stays in memory.
    parts: []const pack.Part,
    looks: []const gpu.Material,
    lamp_count: u32,
    /// Where light is measured.
    grid: Grid,

    vertices: vk.Buffer(gpu.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(gpu.Material),
    nodes: vk.Buffer(gpu.Node),
    triangles: vk.Buffer(gpu.Triangle),
    lamps: vk.Buffer(gpu.Lamp),

    pub fn init(gpa: std.mem.Allocator, g: *vk.Gpu, file: pack.Map) !Map {
        const tree: Tree = try .build(gpa, file);
        defer tree.free(gpa);
        const top = tree.nodes[0];
        const looks = file.list(.material);
        const lamps = file.list(.lamps);
        return .{
            .parts = file.list(.parts),
            .looks = looks,
            .lamp_count = @intCast(lamps.len),
            .grid = .between(top.low, top.high, 1),
            .vertices = try g.upload(gpu.Vertex, file.list(.vertices)),
            .indices = try g.upload(u32, file.list(.indices)),
            .materials = try g.upload(gpu.Material, looks),
            .nodes = try g.upload(gpu.Node, tree.nodes),
            .triangles = try g.upload(gpu.Triangle, tree.triangles),
            .lamps = try g.upload(gpu.Lamp, lamps),
        };
    }

    pub fn free(self: Map, g: *vk.Gpu) void {
        inline for (.{ self.vertices, self.indices, self.materials, self.nodes, self.triangles, self.lamps }) |b| g.freeBuffer(b);
    }

    /// Tells the shaders where it is.
    pub fn describe(self: *const Map, frame: *gpu.Frame) void {
        frame.vertices = self.vertices.address;
        frame.materials = self.materials.address;
        frame.nodes = self.nodes.address;
        frame.triangles = self.triangles.address;
        frame.lamps = self.lamps.address;
        frame.lamp_count = self.lamp_count;
    }

    /// Wire fences have holes, so they are left out when only depth is drawn, and cast no shadow yet.
    pub fn draw(self: *const Map, cmd: c.VkCommandBuffer, pipeline: c.VkPipeline, fences: enum { with_fences, no_fences }) void {
        vk.use(cmd, pipeline);
        dev.CmdBindIndexBuffer(cmd, self.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
        for (self.parts) |p| {
            if (fences == .no_fences and self.looks[p.material].kind == .fence) continue;
            // The shader finds the material through the instance number.
            dev.CmdDrawIndexed(cmd, p.count, 1, p.first, 0, p.material);
        }
    }
};
