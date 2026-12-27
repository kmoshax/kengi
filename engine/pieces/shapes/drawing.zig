//! How shapes are drawn. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("shapes").layout;
const Shown = @import("shapes").Shown;
const Shared = @import("bridge").Shared;
const Memory = @import("memory.zig").Memory;
const placing = @import("placing.zig");
const Shelf = @import("shelf.zig").Shelf;
const Standing = @import("standing.zig").Standing;
const Ball = drawing.Ball;
const Drawing = drawing.Drawing;
const Range = drawing.Things.Range;

const Pipelines = drawing.Pipelines("shapes", .{
    .shadow = Drawing{ .vertex = "shapeShadowVertex", .shadow = true },
    .solid = Drawing{ .vertex = "shapeVertex", .pixel = "shapePixel" },
    .clear = Drawing{ .vertex = "shapeVertex", .pixel = "clearShapePixel", .clear = true },
});

/// What is held before the eyes is solid as a whole.
const Way = enum { solid, clear, in_front };

pub const Piece = struct {
    /// Whatever a game can show. They must live as long as this does.
    files: []const scene.Map = &.{},
    /// Has the loose parts of the map, which come after all files.
    level: ?scene.Map = null,
    /// So many scans of shapes and people come before those that the map names.
    scans_before: usize = 0,
    /// Its files are still being read. What it is drawn with can already be made ready.
    is_expected: bool = false,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    shelf: ?Shelf = null,
    memory: Memory = .{},
    standing: Standing = .{},
    things: Range = .{},
    /// Panes that one sees through. They throw no shadow.
    clear_things: Range = .{},
    /// Those that are drawn in front of everything. They throw a shadow only on each other.
    things_in_front: Range = .{},
    gpa: std.mem.Allocator = undefined,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        const has_loose = if (self.level) |level| level.list(.loose).len > 0 else false;
        return self.is_expected or self.files.len > 0 or has_loose;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    /// Everything else is the same in every world.
    pub fn change(self: *Piece, gpu: *vk.Gpu, new: Piece) void {
        if (self.shelf) |*shelf| {
            shelf.free(gpu);
            self.memory.free(self.gpa);
            self.standing.free(gpu);
        }
        self.* = .{ .files = new.files, .level = new.level, .scans_before = new.scans_before, .pipelines = self.pipelines };
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        const shelf = if (self.shelf) |*shelf| shelf else return;
        shelf.free(gpu);
        self.memory.free(self.gpa);
        self.standing.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.shelf == null) {
            self.shelf = try .init(shot.gpa, shot.gpu, self.files, self.level, self.scans_before);
            self.gpa = shot.gpa;
        }
        const share = &shot.shared.pieces.shapes;
        try self.standing.follow(shot.gpa, shot.gpu, &share.still, self.shelf.?.shapes);
        const shown = share.list();
        const placed = shot.room.take(layout.Placed, shown.len) orelse return error.NoRoom;
        self.memory.beginPicture();
        for (shown, placed.items) |one, *place| place.* = try self.memory.follow(self.gpa, one, placing.poseOf(one));
        self.things = try self.addThings(shot, shown, placed.items, .solid);
        self.clear_things = try self.addThings(shot, shown, placed.items, .clear);
        self.things_in_front = try self.addThings(shot, shown, placed.items, .in_front);

        const here = shot.room.take(layout.Shapes, 1) orelse return error.NoRoom;
        here.items[0] = .{
            .vertices = self.shelf.?.vertices.address,
            .materials = self.shelf.?.materials.address,
            .placed = placed.address,
            .still = self.standing.placed.address,
        };
        return here.address.as(u32);
    }

    fn addThings(self: *const Piece, shot: *const drawing.Shot, shown: []const Shown, placed: []const layout.Placed, which: Way) !Range {
        const first = shot.things.count();
        for (shown, placed, 0..) |one, place, number| {
            for (self.shelf.?.shapes[one.shape]) |portion| {
                const way: Way = if (one.is_in_front) .in_front else if (portion.is_clear) .clear else .solid;
                if (way != which) continue;
                const ball = if (one.is_in_front) Ball.inFront(shot.frame.eye) else placing.ballOf(portion, place.now);
                try shot.things.add(&.{placing.thingOf(one, number, portion, ball)});
            }
        }
        switch (which) {
            .solid => try self.standing.add(shot, .solid),
            .clear => try self.standing.add(shot, .clear),
            .in_front => {},
        }
        return shot.things.since(first, if (which == .clear) .clear else .solid);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const shelf = if (self.shelf) |*shelf| shelf else return;
        vk.device.CmdBindIndexBuffer(canvas.commands, shelf.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        switch (stage) {
            .shadow => {
                vk.use(canvas.commands, self.pipelines.get(.shadow));
                canvas.draw(self.things);
            },
            .shadow_in_front => {
                vk.use(canvas.commands, self.pipelines.get(.shadow));
                canvas.draw(self.things_in_front);
            },
            .solid, .late => {
                vk.use(canvas.commands, self.pipelines.get(.solid));
                canvas.draw(self.things);
                canvas.draw(self.things_in_front);
            },
            .stain => {},
            .clear => {
                vk.use(canvas.commands, self.pipelines.get(.clear));
                canvas.draw(self.clear_things);
            },
        }
    }
};
