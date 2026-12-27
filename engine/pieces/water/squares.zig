//! The pictures of the waves: one square of each group, worked out anew for every picture.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("water").layout;
const Share = @import("water").Share;
const Painting = drawing.Painting;
const Pixel = layout.Pixel;
const c = vk.c;

pub const Squares = struct {
    /// How far a group moves the water, and how it catches the light.
    moves: [layout.lifting_groups]Numbered,
    slopes: [layout.group_count]Numbered,
    /// Three numbers that a shader writes, because only the GPU knows whether water is seen.
    groups: vk.Buffer(u32),

    const Numbered = struct { painting: Painting, number: u32 };

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *drawing.Bindings) !Squares {
        var self: Squares = undefined;
        for (&self.moves) |*made| made.* = try make(gpa, gpu, bindings);
        for (&self.slopes) |*made| made.* = try make(gpa, gpu, bindings);
        self.groups = try .init(gpu, 3, .gpu);
        return self;
    }

    fn make(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *drawing.Bindings) !Numbered {
        const painting: Painting = try .init(gpu, layout.square_side, layout.square_levels);
        return .{ .painting = painting, .number = try bindings.add(gpa, painting.image) };
    }

    pub fn free(self: *Squares, gpu: *vk.Gpu) void {
        for (self.moves) |made| made.painting.free(gpu);
        for (self.slopes) |made| made.painting.free(gpu);
        self.groups.free(gpu);
    }

    pub fn describe(self: *const Squares, share: *const Share, room: *drawing.Room) !shaders.At(layout.Square) {
        const list = room.take(layout.Square, layout.group_count) orelse return error.NoRoom;
        for (list.items, share.waves.groups, self.slopes, 0..) |*square, known, slopes, group| {
            square.* = known;
            square.slope_picture = slopes.number;
            square.slopes = slopes.painting.pixels.address.as(Pixel);
            if (group >= layout.lifting_groups) continue;
            square.move_picture = self.moves[group].number;
            square.moves = self.moves[group].painting.pixels.address.as(Pixel);
        }
        return list.address;
    }

    /// Until somebody finds water in the picture, nothing is worked out.
    pub fn forget(self: *const Squares, commands: c.VkCommandBuffer) void {
        vk.clear(commands, self.groups.handle);
    }

    pub fn work(self: *const Squares, commands: c.VkCommandBuffer, pipeline: c.VkPipeline) void {
        vk.computeCounted(commands, pipeline, self.groups.handle);
        for (self.moves) |made| made.painting.show(commands);
        for (self.slopes) |made| made.painting.show(commands);
    }
};
