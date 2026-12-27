const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const Cut = @import("map_cutting").Cut;
const Bunch = @import("map_cutting").Bunch;
const Range = @import("map_cutting").Range;
const Tile = @import("map_cutting").Tile;
const Way = @import("map_cutting").Way;
const layout = @import("map").layout;
const Grid = @import("drawing").Grid;
const Lamp = @import("scene").Lamp;

/// In which each lamp remembers how far it sees, four directions in each.
const sight_numbers = shaders.sight_size * shaders.sight_size;

/// Metres from the middle of a lamp to its own edge.
const lamp_radius = 0.05;

/// A map on the GPU: its triangles to draw, and the tree over them that light travels through.
pub const Mesh = struct {
    gpa: std.mem.Allocator,
    /// Its triangles in groups, and which of them are drawn in each way. They belong to whoever has cut them.
    things: []const shaders.Thing,
    ranges: std.EnumArray(Way, Range),
    tiles: []const Tile,
    bunches: []const Bunch,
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

    /// The lamps are as the map has marked them.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, cut: Cut, materials: []const shaders.Material, marked: []const Lamp) !Mesh {
        const level = 1;
        const root = cut.nodes[0];
        const sights: vk.Buffer(u32) = try .init(gpu, @max(1, marked.len * sight_numbers), .gpu);
        return .{
            .gpa = gpa,
            .things = cut.things,
            .ranges = cut.ranges,
            .tiles = cut.tiles,
            .bunches = cut.bunches,
            .grid = .between(root.low, root.high, level),
            .vertices = try .with(gpu, cut.vertices),
            .copies = try .with(gpu, cut.copies),
            .indices = try .with(gpu, cut.indices),
            .materials = try .with(gpu, materials),
            .nodes = try .with(gpu, cut.nodes),
            .triangles = try .with(gpu, cut.triangles),
            .sights = sights,
            .lamps = try lampsOf(gpa, marked, sights.address),
        };
    }

    fn lampsOf(gpa: std.mem.Allocator, marked: []const Lamp, sights: shaders.At(u32)) ![]const shaders.Lamp {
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
