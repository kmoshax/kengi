//! How water is drawn, and what is seen from inside of it. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("water").layout;
const Share = @import("water").Share;
const Waves = @import("water").Waves;
const Shared = @import("bridge").Shared;
const Patches = @import("patches.zig").Patches;
const Squares = @import("squares.zig").Squares;
const most_patches = @import("patches.zig").most;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;
const V3 = math.V3;
const splat = math.splat;

const Pipelines = drawing.Pipelines("water", .{
    .squares = Computing{ .shader = "waterSquares" },
    .surface = Drawing{ .vertex = "waterVertex", .pixel = "waterPixel", .tints = true, .writes_depth = true },
});

/// Metres from the eye to where a picture begins.
const picture_distance = 0.05;

pub const Piece = struct {
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    squares: ?Squares = null,
    patch_count: u32 = 0,

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.water.is_there;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.squares) |*squares| squares.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const share = &shot.shared.pieces.water;
        const clock = shot.shared.clock_ahead;
        if (self.squares == null) self.squares = try .init(shot.gpa, shot.gpu, shot.bindings);
        const squares = &self.squares.?;

        const here = shot.room.take(layout.Sea, 1) orelse return error.NoRoom;
        here.items[0] = .{
            .color = share.color,
            .level = share.level,
            .thickness = share.thickness,
            .clock = Waves.inPeriod(clock),
            .waves = try wavesNow(share, clock, shot.room),
            .squares = try squares.describe(share, shot.room),
            .reach = try reachOf(share, shot.room),
            .patches = try self.findPatches(share, shot),
        };
        fillWithMurk(shot, share, clock);
        return here.address.as(u32);
    }

    fn wavesNow(share: *const Share, clock: f64, room: *drawing.Room) !shaders.At(layout.Wave) {
        const waves = &share.waves;
        const list = room.take(layout.Wave, waves.height.len) orelse return error.NoRoom;
        for (list.items, waves.along_x, waves.along_z, waves.height, 0..) |*wave, x, z, height, index| {
            wave.* = .{ .way = .{ x, z }, .height = height, .turn = waves.turnOf(index, clock) };
        }
        return list.address;
    }

    fn reachOf(share: *const Share, room: *drawing.Room) !shaders.At(u32) {
        const parts = &share.reach.parts;
        const bytes = room.take(u8, parts.len) orelse return error.NoRoom;
        @memcpy(bytes.items, parts);
        return bytes.address.as(u32);
    }

    fn findPatches(self: *Piece, share: *const Share, shot: *const drawing.Shot) !shaders.At(layout.Patch) {
        const room = shot.room.take(layout.Patch, most_patches) orelse return error.NoRoom;
        var patches: Patches = .{
            .out = room.items,
            .view = .{ .frame = shot.frame, .shadow = false },
            .level = share.level,
            .margin = 2,
        };
        patches.addAll();
        self.patch_count = @intCast(patches.count);
        return room.address;
    }

    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        const squares = if (self.squares) |*squares| squares else return;
        squares.work(canvas.commands, self.pipelines.get(.squares));
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        if (stage != .clear) return;
        const corners = layout.patch_quads * layout.patch_quads * 6;
        vk.use(canvas.commands, self.pipelines.get(.surface));
        vk.device.CmdDraw(canvas.commands, corners, self.patch_count, 0, 0);
    }
};

fn fillWithMurk(shot: *const drawing.Shot, share: *const Share, clock: f64) void {
    const eye: V3 = shot.frame.eye;
    const lowest: V3 = .{ eye[0], @min(eye[1], share.level - 0.01), eye[2] };
    if (shot.shared.isDry(lowest)) return;

    const surface = share.surface(eye, clock);
    // No dust hangs in water.
    if (eye[1] < surface.height) shot.frame.dust = 0;
    shot.frame.murk = .{
        .color = share.color,
        .thickness = share.thickness,
        .above = (eye[1] - surface.height) * surface.away[1],
        .away = surface.away * splat(picture_distance),
    };
}
