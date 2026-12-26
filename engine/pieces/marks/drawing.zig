//! How marks are drawn. drawing.zig in `drawing` says what the renderer asks.
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("marks").layout;
const Shared = @import("bridge").Shared;

const Pipelines = drawing.Pipelines("marks", .{
    .flat = drawing.Drawing{ .vertex = "markVertex", .pixel = "markPixel", .stains = true },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    count: u32 = 0,

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.marks.is_wanted;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn change(_: *Piece, _: *vk.Gpu, _: Piece) void {}

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const left = shot.shared.pieces.marks.left();
        const places = shot.room.take(layout.Mark, left.len) orelse return error.NoRoom;
        @memcpy(places.items, left);
        self.count = @intCast(left.len);

        const here = shot.room.take(layout.Marks, 1) orelse return error.NoRoom;
        here.items[0] = .{ .left = places.address };
        return here.address.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        if (stage != .stain) return;
        canvas.say(0, .{ 0, 0 });
        vk.use(canvas.commands, self.pipelines.get(.flat));
        vk.device.CmdDraw(canvas.commands, 6, self.count, 0, 0);
    }
};
