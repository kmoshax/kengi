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
    .cover_squares = Computing{ .shader = "coverSquares" },
    .grow_patches = Computing{ .shader = "growPatches" },
    .begin_choosing = Computing{ .shader = "beginChoosing" },
    .choose_squares = Computing{ .shader = "chooseSquares" },
    .end_sowing = Computing{ .shader = "endSowing" },
    .choose_blades = Computing{ .shader = "chooseBlades" },
    .choose_tiles = Computing{ .shader = "chooseTiles" },
    .choose_trees = Computing{ .shader = "chooseTrees" },
    .choose_placed = Computing{ .shader = "choosePlacedOnes" },
    .end_choosing = Computing{ .shader = "endChoosing" },

    .blades = Drawing{ .vertex = "bladeVertex", .pixel = "bladePixel" },
    .stalks = Drawing{ .vertex = "stalkVertex", .pixel = "stalkPixel" },
    .leaves = Drawing{ .vertex = "leafVertex", .pixel = "leafPixel" },
    .near_leaves = Drawing{ .vertex = "nearLeafVertex", .pixel = "nearLeafPixel" },
    .sticks = Drawing{ .vertex = "stickVertex", .pixel = "stickPixel" },
    .bodies = Drawing{ .vertex = "bodyVertex", .pixel = "bodyPixel" },
    .stones = Drawing{ .vertex = "stoneVertex", .pixel = "stonePixel" },
    .leaf_shadows = Drawing{ .vertex = "leafShadowVertex", .shadow = true },
    .stick_shadows = Drawing{ .vertex = "stickShadowVertex", .shadow = true },
    .body_shadows = Drawing{ .vertex = "bodyShadowVertex", .shadow = true },
    .stone_shadows = Drawing{ .vertex = "stoneShadowVertex", .shadow = true },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    garden: ?Garden = null,
    /// Whether the crowns over each square are known.
    is_covered: bool = false,
    /// What each view showed when plants were chosen for it. The picture is always chosen anew.
    seen: [views]?[16]f32 = @splat(null),

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.plants.side > 0 or shared.pieces.plants.placed_count > 0;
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
            const garden: Garden = try .init(shot.gpa, shot.gpu, share);
            if (self.garden) |*old| old.free(shot.gpu);
            self.garden = garden;
            self.seen = @splat(null);
            self.is_covered = false;
        }
        const garden = &self.garden.?;

        if (garden.side > 0) {
            shot.frame.blades_end = layout.square * (layout.near_squares / 2 - 1);
            shot.frame.grass = garden.color;
        }
        const here = shot.room.take(layout.Plants, 1) orelse return error.NoRoom;
        here.items[0] = garden.describe(share, shot.frame.eye);
        return here.address.as(u32);
    }

    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        if (self.garden.?.side > 0) self.computeSquares(canvas);
        self.chooseFor(canvas);
        for (canvas.frame.suns[0..layout.shadow_maps_with_trees], self.seen[1..][0..layout.shadow_maps_with_trees], 1..) |sun, *seen, view| {
            const is_same = if (seen.*) |before| std.mem.eql(f32, &before, &sun) else false;
            if (is_same) continue;
            self.chooseFor(&canvas.of(@intCast(view)));
            seen.* = sun;
        }
    }

    /// What only hills need.
    fn computeSquares(self: *Piece, canvas: *const drawing.Canvas) void {
        const groups = layout.near_squares / 8;
        vk.compute(canvas.commands, self.pipelines.get(.light_herbs), groups + 1, groups + 1);
        vk.compute(canvas.commands, self.pipelines.get(.grow_patches), layout.near_patches / 8, layout.near_patches / 8);

        if (self.is_covered) return;
        const across = (self.garden.?.side + 7) / 8;
        vk.compute(canvas.commands, self.pipelines.get(.cover_squares), across, across);
        self.is_covered = true;
    }

    fn chooseFor(self: *const Piece, canvas: *const drawing.Canvas) void {
        const garden = &self.garden.?;
        canvas.say(0, .{ garden.placed_count, 0 });
        vk.compute(canvas.commands, self.pipelines.get(.begin_choosing), 1, 1);
        if (garden.placed_count > 0) vk.compute(canvas.commands, self.pipelines.get(.choose_placed), garden.placed_count / 64 + 1, 1);
        if (garden.side > 0) self.chooseSquares(canvas);
        vk.compute(canvas.commands, self.pipelines.get(.end_choosing), 1, 1);
    }

    fn chooseSquares(self: *const Piece, canvas: *const drawing.Canvas) void {
        const garden = &self.garden.?;
        if (canvas.view == 0) {
            const groups = layout.near_squares / 8;
            vk.compute(canvas.commands, self.pipelines.get(.choose_squares), groups, groups);
            vk.compute(canvas.commands, self.pipelines.get(.end_sowing), 1, 1);
            vk.computeCounted(canvas.commands, self.pipelines.get(.choose_blades), garden.sown.handle);
        }
        vk.compute(canvas.commands, self.pipelines.get(.choose_tiles), garden.tileGroups(canvas.frame, canvas.view), 1);
        vk.computeCounted(canvas.commands, self.pipelines.get(.choose_trees), garden.chosen[canvas.view].tiles.handle);
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const garden = if (self.garden) |*garden| garden else return;
        vk.device.CmdBindIndexBuffer(canvas.commands, garden.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        switch (stage) {
            .solid => {
                self.drawChosen(canvas, .stones, &.{ .stones_near, .stones_far });
                self.drawChosen(canvas, .bodies, &.{ .bodies_fine, .bodies_middle, .bodies_coarse });
                self.drawChosen(canvas, .sticks, &.{ .sticks_round, .sticks_thin });
                self.drawChosen(canvas, .near_leaves, &.{.leaves_near});
                self.drawChosen(canvas, .leaves, &.{ .leaves_middle, .leaves_far });
                self.drawChosen(canvas, .blades, &.{ .blades_near, .blades_far });
                self.drawChosen(canvas, .stalks, &.{.stalks});
            },
            .shadow => {
                if (canvas.view > layout.shadow_maps_with_trees) return;
                self.drawChosen(canvas, .stone_shadows, &.{.stones_far});
                self.drawChosen(canvas, .body_shadows, &.{ .bodies_fine, .bodies_middle, .bodies_coarse });
                self.drawChosen(canvas, .stick_shadows, &.{.sticks_thin});
                self.drawChosen(canvas, .leaf_shadows, &.{ .leaves_middle, .leaves_far });
            },
            .clear => {},
        }
    }

    fn drawChosen(self: *const Piece, canvas: *const drawing.Canvas, way: Pipelines.Way, what: []const Drawn) void {
        const size = @sizeOf(shaders.Draw);
        vk.use(canvas.commands, self.pipelines.get(way));
        for (what) |one| {
            canvas.say(0, .{ 0, @backingInt(one) });
            const draws = self.garden.?.chosen[canvas.view].draws.handle;
            vk.device.CmdDrawIndexedIndirect(canvas.commands, draws, @backingInt(one) * size, 1, size);
        }
    }
};
