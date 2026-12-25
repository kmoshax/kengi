//! How plants are drawn. The GPU chooses which. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("plants").layout;
const Shared = @import("bridge").Shared;
const Garden = @import("garden.zig").Garden;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;

const Pipelines = drawing.Pipelines("plants", .{
    .light_herbs = Computing{ .shader = "lightHerbs" },
    .choose_blades = Computing{ .shader = "chooseBlades" },
    .blades = Drawing{ .vertex = "bladeVertex", .pixel = "bladePixel" },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    garden: ?Garden = null,
    /// What the GPU draws in this picture, after it has chosen.
    draws: vk.c.VkBuffer = null,
    first_draw: usize = 0,

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.plants.side > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.garden) |*garden| garden.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const share = &shot.shared.pieces.plants;
        const is_outdated = if (self.garden) |*garden| garden.version != share.version else true;
        if (is_outdated) {
            shot.gpu.waitUntilIdle();
            if (self.garden) |*garden| garden.free(shot.gpu);
            self.garden = null;
            self.garden = try .init(shot.gpu, share);
        }
        const garden = &self.garden.?;

        const draws = shot.room.take(layout.Draw, garden.draws.len) orelse return error.NoRoom;
        @memcpy(draws.items, &garden.draws);
        self.draws = shot.room.buffer.handle;
        self.first_draw = @intFromPtr(draws.items.ptr) - @intFromPtr(shot.room.buffer.items.ptr);

        shot.frame.blades_end = layout.square * (layout.near_squares / 2 - 1);
        shot.frame.grass = garden.color;
        const here = shot.room.take(layout.Plants, 1) orelse return error.NoRoom;
        here.items[0] = garden.describe(share, shot.frame.eye);
        here.items[0].draws = draws.address;
        return here.address.as(u32);
    }

    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        const groups = layout.near_squares / 8;
        vk.compute(canvas.commands, self.pipelines.get(.light_herbs), groups + 1, groups + 1);
        vk.compute(canvas.commands, self.pipelines.get(.choose_blades), groups, groups);
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const garden = if (self.garden) |*garden| garden else return;
        if (stage != .solid) return;

        vk.device.CmdBindIndexBuffer(canvas.commands, garden.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        vk.use(canvas.commands, self.pipelines.get(.blades));
        canvas.say(layout.pieces_near, .{ 0, 0 });
        self.drawChosen(canvas, .blades_near);
        canvas.say(layout.pieces_far, .{ 0, 0 });
        self.drawChosen(canvas, .blades_far);
    }

    fn drawChosen(self: *const Piece, canvas: *const drawing.Canvas, what: layout.Drawn) void {
        const size = @sizeOf(layout.Draw);
        vk.device.CmdDrawIndexedIndirect(canvas.commands, self.draws, self.first_draw + @backingInt(what) * size, 1, size);
    }
};
