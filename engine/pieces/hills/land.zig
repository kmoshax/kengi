const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const hills = @import("hills");
const layout = hills.layout;
const Patches = @import("patches.zig").Patches;

const indices_of_cell = 6;

/// Hills on the GPU.
pub const Land = struct {
    gpa: std.mem.Allocator,
    version: u32,
    patches: Patches,
    heights: vk.Buffer(f32),
    covers: vk.Buffer(u32),
    soils: vk.Buffer(shaders.Material),
    tops: vk.Buffer(f32),
    /// The two triangles of every cell of a patch.
    indices: vk.Buffer(u32),

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, share: *const hills.Share) !Land {
        const count = @as(usize, share.side) * share.side;
        const heights = share.heights[0..count];
        const patches: Patches = try .init(gpa, share.walls(undefined), heights);
        errdefer patches.free(gpa);

        const indices: vk.Buffer(u32) = try .init(gpu, layout.patch_cells * layout.patch_cells * indices_of_cell, .gpu);
        writeIndices(indices.items);
        const tiles = share.side / layout.tile_points;
        const tops: vk.Buffer(f32) = try .init(gpu, tiles * tiles, .gpu);
        for (tops.items, 0..) |*top, tile| top.* = highestIn(heights, share.side, tile % tiles, tile / tiles);

        return .{
            .gpa = gpa,
            .version = share.version,
            .patches = patches,
            .heights = try .with(gpu, heights),
            .covers = try .with(gpu, share.covers[0..count]),
            .soils = try .with(gpu, &share.soils),
            .tops = tops,
            .indices = indices,
        };
    }

    pub fn free(self: *Land, gpu: *vk.Gpu) void {
        self.patches.free(self.gpa);
        inline for (.{ self.heights, self.covers, self.soils, self.tops, self.indices }) |buffer| buffer.free(gpu);
    }

    /// Row by row. Each cell is cut from its first corner to its last, as in `Triangle` of hills.zig.
    fn writeIndices(out: []u32) void {
        const row = layout.patch_cells + 1;
        for (0..layout.patch_cells) |z| for (0..layout.patch_cells) |x| {
            const first: u32 = @intCast(z * row + x);
            out[(z * layout.patch_cells + x) * indices_of_cell ..][0..indices_of_cell].* = .{ first, first + row + 1, first + 1, first, first + row, first + row + 1 };
        };
    }

    /// Of all points of a tile, and those where the next ones begin.
    fn highestIn(heights: []const f32, side: usize, x: usize, z: usize) f32 {
        const across = layout.tile_points;
        var highest = -std.math.inf(f32);
        for (z * across..@min(side, (z + 1) * across + 1)) |row| {
            for (heights[row * side ..][x * across .. @min(side, (x + 1) * across + 1)]) |height| highest = @max(highest, height);
        }
        return highest;
    }

    pub fn describe(self: *const Land) layout.Hills {
        return .{ .covers = self.covers.address, .soils = self.soils.address, .tops = self.tops.address };
    }

    pub fn draw(self: *const Land, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        vk.device.CmdBindIndexBuffer(canvas.commands, self.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        self.patches.draw(canvas, stage, @intCast(self.indices.items.len));
    }
};
