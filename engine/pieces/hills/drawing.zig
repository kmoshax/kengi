//! How hills are drawn, and what they do to the light. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("hills").layout;
const Shared = @import("bridge").Shared;
const Land = @import("land.zig").Land;
const Drawing = drawing.Drawing;

const Pipelines = drawing.Pipelines("hills", .{
    .shadow = Drawing{ .vertex = "hillShadowVertex", .shadow = true },
    .solid = Drawing{ .vertex = "hillVertex", .pixel = "hillPixel" },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    land: ?Land = null,
    things: drawing.Things.Range = .{},

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.hills.side > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.land) |*land| land.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const share = &shot.shared.pieces.hills;
        const is_outdated = if (self.land) |*land| land.version != share.version else true;
        if (is_outdated) {
            const land: Land = try .init(shot.gpa, shot.gpu, share);
            if (self.land) |*old| old.free(shot.gpu);
            self.land = land;
        }
        const land = &self.land.?;

        self.things = try land.addTo(shot.things, shot.frame.eye);
        shot.frame.heights = land.heights.address;
        shot.frame.heights_side = share.side;
        shot.measure(.around(shot.frame.eye, share.version, shot.gpu.strong));

        const here = shot.room.take(layout.Hills, 1) orelse return error.NoRoom;
        here.items[0] = land.describe();
        return here.address.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const land = if (self.land) |*land| land else return;
        vk.use(canvas.commands, self.pipelines.get(switch (stage) {
            .shadow => .shadow,
            .solid, .late => .solid,
            .shadow_in_front, .stain, .clear => return,
        }));
        vk.device.CmdBindIndexBuffer(canvas.commands, land.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        canvas.draw(self.things);
    }
};
