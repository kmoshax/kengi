const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Drawing = drawing.Drawing;
const Grid = drawing.Grid;
const Plan = drawing.Plan;
const Tree = @import("tree.zig").Tree;
const c = vk.c;
const device = vk.device;

const Pipelines = drawing.Pipelines("map", .{
    .solid = Drawing{ .vertex = "meshVertex", .pixel = "meshPixel" },
    .depth = Drawing{ .vertex = "meshVertex" },
    .shadow = Drawing{ .vertex = "meshShadowVertex", .shadow = true },
    .look = drawing.Computing{ .shader = "lookAround" },
});

/// How many of them each lamp remembers.
const directions = shaders.sight_size * shaders.sight_size;

/// A map on the GPU: its triangles to draw, and the tree over them that light travels through.
pub const Map = struct {
    /// Lists in the file, which stays in memory.
    parts: []const scene.Part,
    looks: []const shaders.Material,
    /// Where light is measured.
    grid: Grid,

    pipelines: Pipelines = .{},
    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    materials: vk.Buffer(shaders.Material),
    nodes: vk.Buffer(shaders.Node),
    triangles: vk.Buffer(shaders.Triangle),
    lamps: vk.Buffer(shaders.Lamp),
    lamp_count: u32,
    /// How far each lamp sees, and whether they have looked yet.
    sights: vk.Buffer(f32),
    has_looked: bool = false,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, file: scene.Map) !Map {
        const tree: Tree = try .build(gpa, file);
        defer tree.free(gpa);
        const root = tree.nodes[0];
        const lamps = file.list(.lamps);
        return .{
            .parts = file.list(.parts),
            .looks = file.list(.material),
            .grid = .between(root.low, root.high, Grid.map_level),
            .vertices = try .with(gpu, file.list(.vertices)),
            .indices = try .with(gpu, file.list(.indices)),
            .materials = try .with(gpu, file.list(.material)),
            .nodes = try .with(gpu, tree.nodes),
            .triangles = try .with(gpu, tree.triangles),
            .lamps = try .with(gpu, lamps),
            .lamp_count = @intCast(lamps.len),
            .sights = try .init(gpu, @max(1, lamps.len * directions), .gpu),
        };
    }

    pub fn free(self: Map, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        inline for (.{ self.vertices, self.indices, self.materials, self.nodes, self.triangles, self.lamps, self.sights }) |buffer| buffer.free(gpu);
    }

    /// Tells the shaders where it is.
    pub fn describe(self: *const Map, frame: *shaders.Frame) void {
        frame.vertices = self.vertices.address;
        frame.materials = self.materials.address;
        frame.nodes = self.nodes.address;
        frame.triangles = self.triangles.address;
        frame.lamps = self.lamps.address;
        frame.lamp_count = self.lamp_count;
        frame.sights = self.sights.address;
    }

    /// Few probes at a time, because a ray through many triangles is slow.
    pub fn plan(self: *const Map, strong: bool) Plan {
        return .still(self.grid, if (strong) 192 else 48, strong);
    }

    /// Before the first picture every lamp looks around. It never has to again, because nothing in a map moves.
    pub fn lookAround(self: *Map, commands: c.VkCommandBuffer) void {
        if (self.has_looked) return;
        vk.compute(commands, self.pipelines.get(.look), directions / 64, self.lamp_count);
        self.has_looked = true;
    }

    pub fn draw(self: *const Map, commands: c.VkCommandBuffer, what: enum { shadow, solid }) void {
        switch (what) {
            .shadow => self.drawParts(commands, .shadow, .without_fences),
            .solid => {
                // Depth first, so the costly part runs only for what can be seen.
                self.drawParts(commands, .depth, .without_fences);
                self.drawParts(commands, .solid, .with_fences);
            },
        }
    }

    /// Wire fences have holes, so they are left out when only depth is drawn, and cast no shadow yet.
    fn drawParts(self: *const Map, commands: c.VkCommandBuffer, way: Pipelines.Way, fences: enum { with_fences, without_fences }) void {
        vk.use(commands, self.pipelines.get(way));
        device.CmdBindIndexBuffer(commands, self.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
        for (self.parts) |part| {
            const is_fence = self.looks[part.material].kind == .fence;
            if (is_fence and fences == .without_fences) continue;
            // The shader finds the material through the instance number.
            device.CmdDrawIndexed(commands, part.count, 1, part.first, 0, part.material);
        }
    }
};
