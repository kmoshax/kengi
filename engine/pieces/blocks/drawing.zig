//! How a world of blocks is drawn, and what it does to the light. drawing.zig in `drawing` says what the renderer asks.
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("blocks").layout;
const Cells = @import("blocks").Cells;
const std = @import("std");
const Shared = @import("bridge").Shared;
const Land = @import("land.zig").Land;
const NearestLamps = @import("lamps.zig").NearestLamps;
const max_lamps = @import("lamps.zig").max_lamps;
const Drawing = drawing.Drawing;
const Plan = drawing.Plan;
const V3 = math.V3;

/// For this many pictures after a block changed, light is measured faster.
const recent = 90;

const Pipelines = drawing.Pipelines("blocks", .{
    .shadow = Drawing{ .vertex = "landShadowVertex", .shadow = true },
    .solid = Drawing{ .vertex = "landVertex", .pixel = "landPixel" },
    .dissolving = Drawing{ .vertex = "landVertex", .pixel = "landDissolvingPixel" },
    .clear = Drawing{ .vertex = "landVertex", .pixel = "landClearPixel", .clear = true },
});

pub const Piece = struct {
    pipelines: Pipelines = .{},
    io: std.Io = undefined,
    /// Nothing before the first picture.
    land: ?Land = null,

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.blocks.height > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        self.io = workshop.io;
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.land) |*land| land.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const world = shot.shared.pieces.blocks.walls();
        if (self.land == null) self.land = try .init(shot.gpa, self.io, shot.gpu);
        const land = &self.land.?;
        try land.update(shot);

        const just_changed = shot.count - land.changed < recent;
        shot.plan.* = planAround(shot.frame.eye, world, just_changed, shot.gpu.strong);
        changeLight(shot.frame, world);
        try addLamps(land, shot);

        const here = shot.room.take(layout.Land, 1) orelse return error.NoRoom;
        here.items[0] = land.describe(shot.room, shot.shared.pieces.blocks.height) orelse return error.NoRoom;
        return here.address.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        switch (stage) {
            .shadow => self.drawWith(.shadow, canvas, stage, .whole),
            .solid => {
                self.drawWith(.solid, canvas, stage, .whole);
                self.drawWith(.dissolving, canvas, stage, .dissolving);
            },
            .clear => self.drawWith(.clear, canvas, stage, .whole),
        }
    }

    fn drawWith(self: *const Piece, way: Pipelines.Way, canvas: *const drawing.Canvas, stage: drawing.Stage, which: Land.Which) void {
        const land = if (self.land) |*known| known else return;
        vk.use(canvas.commands, self.pipelines.get(way));
        land.draw(canvas, stage, which);
    }
};

/// Probes stand around the eye, between the blocks.
fn planAround(eye: V3, world: Cells, just_changed: bool, strong: bool) Plan {
    const level = 2;
    const between_blocks = math.splat(0.75);
    const grid: drawing.Grid = if (strong)
        .{ .level = level, .spacing = 2.5, .count = .{ 36, 18, 36 }, .corner = between_blocks }
    else
        .{ .level = level, .spacing = 3.2, .count = .{ 22, 12, 22 }, .corner = between_blocks };

    const usual: u32 = if (strong) 1024 else 64;
    const now = if (just_changed) usual * 2 else usual;
    return .{
        .grid = grid,
        .window = grid.firstNear(eye, world.height),
        .at_first = if (strong) 3072 else now,
        .first_rounds = 4,
        .usual = now,
        .settled = now,
        // What the probes knew is then worth less.
        .fresh = if (just_changed) 0.2 else 0.04,
        // Beyond the probes the land goes on under the open sky.
        .guess_below = .{ 0.34, 0.28, 0.20 },
        .guess_above = .{ 0.55, 0.72, 0.95 },
    };
}

fn changeLight(frame: *shaders.Frame, world: Cells) void {
    // The corners of blocks are shaded already.
    frame.corner_light = .{ 0.4, 1 };

    const x, const y, const z = world.place(frame.eye);
    const kind = world.kinds[world.get(x, y, z)];
    if (kind.surface != .water) return;
    frame.murk = .{ .color = @as(V3, kind.color) * math.splat(0.7), .thickness = 0.13, .leaves = .{ 0.55, 0.9, 0.95 } };
}

fn addLamps(land: *const Land, shot: *const drawing.Shot) !void {
    const lamps = shot.room.take(shaders.Lamp, max_lamps) orelse return error.NoRoom;
    var nearest: NearestLamps = .{ .eye = shot.frame.eye, .out = lamps.items };
    for (land.chosen.items) |node| for (node.lamps) |lamp| nearest.add(lamp);

    shot.frame.lamps = lamps.address;
    shot.frame.lamp_count = @intCast(nearest.count);
    // From the middle of a block to its farthest corner.
    shot.frame.lamp_radius = 0.87;
}
