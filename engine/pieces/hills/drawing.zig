//! How hills are drawn, and what they do to the light. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("hills").layout;
const Shared = @import("bridge").Shared;
const Land = @import("land.zig").Land;
const Drawing = drawing.Drawing;
const V3 = math.V3;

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
        shot.measure(planAround(shot.frame.eye, share.version, shot.gpu.strong));

        const here = shot.room.take(layout.Hills, 1) orelse return error.NoRoom;
        here.items[0] = land.describe();
        return here.address.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const land = if (self.land) |*land| land else return;
        vk.use(canvas.commands, self.pipelines.get(switch (stage) {
            .shadow => .shadow,
            .solid => .solid,
            .stain, .clear => return,
        }));
        vk.device.CmdBindIndexBuffer(canvas.commands, land.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        canvas.draw(self.things);
    }
};

/// Probes stand around the eye, wherever it goes.
fn planAround(eye: V3, version: u32, strong: bool) drawing.Plan {
    const grid: drawing.Grid = .{
        .level = @as(u64, 3) << 32 | version,
        .spacing = if (strong) 3.5 else 5,
        .count = if (strong) .{ 36, 14, 36 } else .{ 20, 10, 20 },
    };
    const nearest: @Vector(3, i32) = @intFromFloat(@floor(eye / math.splat(grid.spacing)));
    const usual: u32 = if (strong) 1024 else 64;
    return .{
        .grid = grid,
        .window = nearest - @as(@Vector(3, i32), grid.count) / @as(@Vector(3, i32), @splat(2)),
        .at_first = if (strong) 3072 else usual,
        .first_rounds = 4,
        .usual = usual,
        .settled = usual,
    };
}
