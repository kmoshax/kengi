//! How shapes are drawn. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("shapes").layout;
const Shown = @import("shapes").Shown;
const Shared = @import("bridge").Shared;
const Memory = @import("memory.zig").Memory;
const Shelf = @import("shelf.zig").Shelf;
const Drawing = drawing.Drawing;

const Pipelines = drawing.Pipelines("shapes", .{
    .shadow = Drawing{ .vertex = "shapeShadowVertex", .shadow = true },
    .solid = Drawing{ .vertex = "shapeVertex", .pixel = "shapePixel" },
});

pub const Piece = struct {
    /// Whatever a game can show. They must live as long as this does.
    files: []const scene.Map = &.{},
    /// Those of the world that come before the ones that these files name.
    scans_before: usize = 0,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    shelf: ?Shelf = null,
    memory: Memory = .{},
    /// How often each one is in this picture. The same shapes follow each other.
    counts: std.ArrayList(u32) = .empty,
    gpa: std.mem.Allocator = undefined,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.files.len > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        const shelf = if (self.shelf) |*shelf| shelf else return;
        shelf.free(gpu);
        self.memory.free(self.gpa);
        self.counts.deinit(self.gpa);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.shelf == null) {
            self.shelf = try .init(shot.gpa, shot.gpu, self.files, self.scans_before);
            self.gpa = shot.gpa;
            try self.counts.resize(self.gpa, self.files.len);
        }
        const shown = shot.shared.pieces.shapes.list();
        const placed = shot.room.take(layout.Placed, shown.len) orelse return error.NoRoom;
        try self.sort(shown, placed.items);

        const here = shot.room.take(layout.Shapes, 1) orelse return error.NoRoom;
        here.items[0] = .{ .vertices = self.shelf.?.vertices.address, .materials = self.shelf.?.materials.address, .placed = placed.address };
        return here.address.as(u32);
    }

    /// Those with the same shape follow each other, so that they are drawn at once.
    fn sort(self: *Piece, shown: []const Shown, placed: []layout.Placed) !void {
        self.memory.beginPicture();
        var filled: usize = 0;
        for (self.counts.items, 0..) |*count, shape| {
            const first = filled;
            for (shown) |one| {
                if (one.shape != shape) continue;
                placed[filled] = try self.memory.follow(self.gpa, one, poseOf(one));
                filled += 1;
            }
            count.* = @intCast(filled - first);
        }
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const shelf = if (self.shelf) |*shelf| shelf else return;
        if (stage == .clear) return;
        vk.use(canvas.commands, self.pipelines.get(if (stage == .shadow) .shadow else .solid));
        vk.device.CmdBindIndexBuffer(canvas.commands, shelf.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);

        var first: u32 = 0;
        for (shelf.shapes, self.counts.items) |parts, count| {
            defer first += count;
            if (count == 0) continue;
            for (parts) |part| {
                canvas.say(0, .{ part.material, 0 });
                vk.device.CmdDrawIndexed(canvas.commands, part.count, count, part.first, 0, first);
            }
        }
    }
};

fn poseOf(shown: Shown) layout.Pose {
    return .{ .at = shown.at, .turned = math.rotation.ofAngles(.{ .yaw = shown.yaw, .pitch = shown.pitch, .roll = shown.roll }) };
}
