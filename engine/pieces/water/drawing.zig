//! How water is drawn, and what is seen from inside of it. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("water").layout;
const Share = @import("water").Share;
const foam = @import("foam.zig");
const Look = @import("water").Look;
const inPeriod = @import("water").inPeriod;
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
    .surface = Drawing{
        .vertex = "waterVertex",
        .pixel = "waterPixel",
        .clear = true,
        .moves = true,
        .hides_itself = true,
    },
});

/// Metres from the eye to where a picture begins.
const picture_distance = 0.05;

pub const Piece = struct {
    pub const looks_behind = true;

    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    squares: ?Squares = null,
    patch_count: u32 = 0,
    /// Nothing before the first picture. Then of the water with that version.
    coast: ?vk.Buffer(layout.CoastPoint) = null,
    version: u32 = 0,
    /// The number of the picture of foam. Never 0 once there is one.
    foam: u32 = 0,

    pub fn isUsed(_: *const Piece, shared: *const Shared) bool {
        return shared.pieces.water.is_there;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.squares) |*squares| squares.free(gpu);
        if (self.coast) |coast| coast.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        const share = &shot.shared.pieces.water;
        const clock = shot.shared.clock_ahead;
        const time = inPeriod(clock);
        try self.takeCoast(shot.gpu, share);
        if (self.squares == null) self.squares = try .init(shot.gpa, shot.gpu, shot.bindings);
        const squares = &self.squares.?;
        if (self.foam == 0) self.foam = try addFoam(shot);

        const here = shot.room.take(layout.Sea, 1) orelse return error.NoRoom;
        here.items[0] = .{
            .color = share.look.color,
            .level = share.look.level,
            .thickness = thicknessOf(share.look),
            .clock = time,
            .waves = try wavesNow(share, time, shot.room),
            .squares = try squares.describe(share, shot.room),
            .patches = try self.findPatches(share, shot),
            .coast = self.coast.?.address,
            .coast_spacing = share.coast.spacing,
            .wave_height = share.look.height,
            .breaker_height = share.breakers.height,
            .breaker_beat = share.breakers.beat(time),
            .breaker_count = share.breakers.count,
            .foam_picture = self.foam,
            .dt = shot.dt,
            .breaker_pause = share.breakers.pause(),
        };
        fillWithMurk(shot, share, clock);
        return here.address.as(u32);
    }

    fn addFoam(shot: *const drawing.Shot) !u32 {
        const pixels = try shot.gpa.alloc(u8, foam.max_bytes);
        defer shot.gpa.free(pixels);
        const made = try foam.make(shot.gpa, pixels);
        const picture: drawing.Picture = .{
            .width = foam.size,
            .height = foam.size,
            .levels = made.levels,
            .format = .gray,
            .bytes = pixels[0..made.bytes],
        };
        return shot.bindings.add(shot.gpa, try picture.upload(shot.gpu));
    }

    fn takeCoast(self: *Piece, gpu: *vk.Gpu, share: *const Share) !void {
        if (self.coast != null and self.version == share.version) return;
        const coast: vk.Buffer(layout.CoastPoint) = try .with(gpu, &share.coast.points);
        if (self.coast) |old| old.free(gpu);
        self.coast = coast;
        self.version = share.version;
    }

    fn wavesNow(share: *const Share, time: f32, room: *drawing.Room) !shaders.At(layout.Wave) {
        const waves = &share.waves;
        const list = room.take(layout.Wave, waves.height.len) orelse return error.NoRoom;
        for (list.items, waves.along_x, waves.along_z, waves.height, 0..) |*wave, x, z, height, index| {
            wave.* = .{ .way = .{ x, z }, .height = height, .turn = waves.turnOf(index, time) };
        }
        return list.address;
    }

    fn findPatches(self: *Piece, share: *const Share, shot: *const drawing.Shot) !shaders.At(layout.Patch) {
        const room = shot.room.take(layout.Patch, most_patches) orelse return error.NoRoom;
        var patches: Patches = .{
            .out = room.items,
            .view = .{ .frame = shot.frame },
            .level = share.look.level,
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
    const lowest: V3 = .{ eye[0], @min(eye[1], share.look.level - 0.01), eye[2] };
    if (shot.shared.isDry(lowest)) return;

    const surface = share.surface(eye, clock);
    // No dust hangs in water.
    if (eye[1] < surface.height) shot.frame.dust = 0;
    shot.frame.murk = .{
        .color = share.look.color,
        .thickness = thicknessOf(share.look),
        .above = (eye[1] - surface.height) * surface.away[1],
        .away = surface.away * splat(picture_distance),
    };
}

/// The share of each colour that is lost on every metre. Water has the colour that it takes away last. That one is nearly gone after
/// `sight` metres.
fn thicknessOf(look: Look) V3 {
    const gone = 3;
    const least = 0.35;
    const color: V3 = look.color;
    const share = color / splat(@reduce(.Max, color));
    return splat(gone * (1 + least) / look.sight) / (share + splat(least));
}
