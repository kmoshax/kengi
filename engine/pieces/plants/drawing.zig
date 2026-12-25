//! How plants are drawn. The GPU chooses which. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("plants").layout;
const Shared = @import("bridge").Shared;
const Garden = @import("garden.zig").Garden;
const views = @import("garden.zig").views;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;
const Drawn = layout.Drawn;

const Pipelines = drawing.Pipelines("plants", .{
    .light_herbs = Computing{ .shader = "lightHerbs" },
    .begin_choosing = Computing{ .shader = "beginChoosing" },
    .choose_blades = Computing{ .shader = "chooseBlades" },
    .choose_tiles = Computing{ .shader = "chooseTiles" },
    .choose_trees = Computing{ .shader = "chooseTrees" },
    .end_choosing = Computing{ .shader = "endChoosing" },

    .blades = Drawing{ .vertex = "bladeVertex", .pixel = "bladePixel" },
    .leaves = Drawing{ .vertex = "leafVertex", .pixel = "leafPixel" },
    .sticks = Drawing{ .vertex = "stickVertex", .pixel = "stickPixel" },
    .leaf_shadows = Drawing{ .vertex = "leafShadowVertex", .shadow = true },
    .stick_shadows = Drawing{ .vertex = "stickShadowVertex", .shadow = true },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    garden: ?Garden = null,
    /// What each view showed when plants were chosen for it. The picture is always chosen anew.
    seen: [views]?[16]f32 = @splat(null),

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
            self.garden = try .init(shot.gpa, shot.gpu, share);
            self.seen = @splat(null);
        }
        const garden = &self.garden.?;

        shot.frame.blades_end = layout.square * (layout.near_squares / 2 - 1);
        shot.frame.grass = garden.color;
        const here = shot.room.take(layout.Plants, 1) orelse return error.NoRoom;
        here.items[0] = garden.describe(share, shot.frame.eye);
        return here.address.as(u32);
    }

    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        const groups = layout.near_squares / 8;
        vk.compute(canvas.commands, self.pipelines.get(.light_herbs), groups + 1, groups + 1);

        self.choose(canvas, 0);
        for (canvas.frame.suns[0..layout.shadow_maps_with_trees], self.seen[1..][0..layout.shadow_maps_with_trees], 1..) |sun, *seen, view| {
            const is_same = if (seen.*) |before| std.mem.eql(f32, &before, &sun) else false;
            if (is_same) continue;
            self.choose(canvas, @intCast(view));
            seen.* = sun;
        }
    }

    fn choose(self: *const Piece, canvas: *const drawing.Canvas, view: u32) void {
        const garden = &self.garden.?;
        canvas.say(0, .{ view, 0 });
        vk.compute(canvas.commands, self.pipelines.get(.begin_choosing), 1, 1);
        if (view == 0) {
            const groups = layout.near_squares / 8;
            vk.compute(canvas.commands, self.pipelines.get(.choose_blades), groups, groups);
        }
        vk.compute(canvas.commands, self.pipelines.get(.choose_tiles), garden.tileGroups(canvas.frame, view), 1);
        vk.computeCounted(canvas.commands, self.pipelines.get(.choose_trees), garden.chosen[view].tiles.handle);
        vk.compute(canvas.commands, self.pipelines.get(.end_choosing), 1, 1);
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const garden = if (self.garden) |*garden| garden else return;
        vk.device.CmdBindIndexBuffer(canvas.commands, garden.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        switch (stage) {
            .solid => {
                self.drawChosen(canvas, .sticks, 0, &.{ .sticks_round, .sticks_thin });
                self.drawChosen(canvas, .leaves, 0, &.{ .leaves_near, .leaves_middle, .leaves_far });
                self.drawChosen(canvas, .blades, 0, &.{ .blades_near, .blades_far });
            },
            .shadow => {
                const view = viewOf(canvas.frame) orelse return;
                self.drawChosen(canvas, .stick_shadows, view, &.{.sticks_thin});
                self.drawChosen(canvas, .leaf_shadows, view, &.{ .leaves_middle, .leaves_far });
            },
            .clear => {},
        }
    }

    /// The shadow map that is drawn now, if trees are in it.
    fn viewOf(frame: *const shaders.Frame) ?u32 {
        for (frame.suns[0..layout.shadow_maps_with_trees], 1..) |sun, view| {
            if (std.mem.eql(f32, &sun, &frame.sun)) return @intCast(view);
        }
        return null;
    }

    fn drawChosen(self: *const Piece, canvas: *const drawing.Canvas, way: Pipelines.Way, view: u32, what: []const Drawn) void {
        const size = @sizeOf(layout.Draw);
        vk.use(canvas.commands, self.pipelines.get(way));
        for (what) |one| {
            canvas.say(0, .{ view, @backingInt(one) });
            const draws = self.garden.?.chosen[view].draws.handle;
            vk.device.CmdDrawIndexedIndirect(canvas.commands, draws, @backingInt(one) * size, 1, size);
        }
    }
};
