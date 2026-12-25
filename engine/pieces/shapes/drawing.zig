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
const Portion = @import("shelf.zig").Portion;
const Shelf = @import("shelf.zig").Shelf;
const Drawing = drawing.Drawing;
const V3 = math.V3;

const Pipelines = drawing.Pipelines("shapes", .{
    .shadow = Drawing{ .vertex = "shapeShadowVertex", .shadow = true },
    .solid = Drawing{ .vertex = "shapeVertex", .pixel = "shapePixel" },
});

pub const Piece = struct {
    /// Whatever a game can show. They must live as long as this does.
    files: []const scene.Map = &.{},
    /// Those of the world that come before the ones that these files name.
    scans_before: usize = 0,
    /// Its files are still being read. What it is drawn with can already be made ready.
    is_expected: bool = false,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    shelf: ?Shelf = null,
    memory: Memory = .{},
    things: drawing.Things.Range = .{},
    gpa: std.mem.Allocator = undefined,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.is_expected or self.files.len > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    /// Even the same shapes have to be brought again, because they count the scans after those of the world.
    pub fn change(self: *Piece, gpu: *vk.Gpu, new: Piece) void {
        const before = self.*;
        self.* = .{ .files = new.files, .scans_before = new.scans_before, .pipelines = before.pipelines };
        if (before.shelf) |shelf| shelf.free(gpu);
        self.memory = before.memory;
        self.gpa = before.gpa;
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        const shelf = if (self.shelf) |*shelf| shelf else return;
        shelf.free(gpu);
        self.memory.free(self.gpa);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.shelf == null) {
            self.shelf = try .init(shot.gpa, shot.gpu, self.files, self.scans_before);
            self.gpa = shot.gpa;
        }
        const shown = shot.shared.pieces.shapes.list();
        const placed = shot.room.take(layout.Placed, shown.len) orelse return error.NoRoom;
        self.memory.beginPicture();
        const first = shot.things.count();
        for (shown, placed.items, 0..) |one, *place, number| {
            place.* = try self.memory.follow(self.gpa, one, poseOf(one));
            try addThings(shot.things, self.shelf.?.shapes[one.shape], place.now, @intCast(number));
        }
        self.things = shot.things.since(first);

        const here = shot.room.take(layout.Shapes, 1) orelse return error.NoRoom;
        here.items[0] = .{ .vertices = self.shelf.?.vertices.address, .materials = self.shelf.?.materials.address, .placed = placed.address };
        return here.address.as(u32);
    }

    fn addThings(things: *drawing.Things, portions: []const Portion, pose: layout.Pose, number: u32) !void {
        for (portions) |portion| _ = try things.add(&.{.{
            .middle = @as(V3, pose.at) + math.rotation.turn(pose.turned, portion.ball.middle),
            .radius = portion.ball.radius,
            .coarsest = 2 * portion.ball.radius,
            .first = portion.first,
            .count = portion.count,
            .number = number << layout.material_bits | portion.material,
        }});
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const shelf = if (self.shelf) |*shelf| shelf else return;
        if (stage == .clear) return;
        vk.use(canvas.commands, self.pipelines.get(if (stage == .shadow) .shadow else .solid));
        vk.device.CmdBindIndexBuffer(canvas.commands, shelf.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        canvas.draw(self.things);
    }
};

fn poseOf(shown: Shown) layout.Pose {
    return .{ .at = shown.at, .turned = math.rotation.ofAngles(.{ .yaw = shown.yaw, .pitch = shown.pitch, .roll = shown.roll }) };
}
