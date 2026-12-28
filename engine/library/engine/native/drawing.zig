//! Writes down what the engine should draw.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const Film = @import("bridge").Film;
const Mouse = @import("input").Mouse;
const Shared = @import("bridge").Shared;
const anglesOf = @import("blend.zig").anglesOf;
const work = @import("work.zig");

const Vec3 = @Vector(3, f64);

pub const Canvas = struct {
    shared: *Shared,
    /// Different for every thing, and the same from one picture to the next.
    painter: u32,
};

/// Nothing when no picture is being made.
pub fn canvas() ?Canvas {
    if (!work.current.is_drawing) return null;
    const who = work.current.who;
    return .{ .shared = work.shared, .painter = @as(u32, who.thing) << 16 | who.slot };
}

pub fn begin() void {
    const shared = work.shared;
    shared.box_count = 0;
    shared.left_out = @splat(0);
    shared.clearPieces();
    shared.overlay.clear();
    shared.lens = .{};
    shared.sounds.clear();
    shared.puff_count = 0;
    shared.flash_count = 0;
    shared.sky = .{ 0, 9, 0.1 };
    shared.ground = .{ 0.17, 0.16, 0.12 };
    shared.film = .natural;
    shared.white = daylight;
    shared.film_speed = 1;
    shared.weather = .{};
    shared.mouse = .held;
    shared.wishes = .{};
}

pub fn seeFrom(eye: Vec3, look: anytype, view: f64, arm: f64) void {
    const to = canvas() orelse return;
    to.shared.camera = .{
        .position = @as(math.V3, @floatCast(eye)),
        .yaw = @floatCast(look.yaw),
        .pitch = @floatCast(look.pitch),
        .roll = @floatCast(look.roll),
        .view = @floatCast(view),
        .arm = @floatCast(arm),
    };
}

pub fn mouse(chosen: anytype) void {
    const to = canvas() orelse return;
    to.shared.mouse = switch (chosen) {
        inline else => |known| @field(Mouse, @tagName(known)),
    };
}

pub fn box(at: Vec3, size: Vec3, color: Vec3, facing: anytype) void {
    const to = canvas() orelse return;
    to.shared.box(to.painter, @floatCast(at), @floatCast(size), anglesOf(facing), @floatCast(color));
}

pub fn glow(from: Vec3, to: Vec3, width: f64, color: Vec3) void {
    puff(.{ .begin = near(from), .end = near(to), .width = @floatCast(width), .color = near(color), .thickness = 0, .kind = .glow });
}

pub fn flame(from: Vec3, to: Vec3, width: f64, color: Vec3) void {
    puff(.{ .begin = near(from), .end = near(to), .width = @floatCast(width), .color = near(color), .thickness = 0, .kind = .flame });
}

pub fn smoke(at: Vec3, width: f64, color: Vec3, thickness: f64) void {
    const hides: f32 = @floatCast(std.math.clamp(thickness, 0, 1));
    puff(.{ .begin = near(at), .end = near(at), .width = @floatCast(width), .color = near(color), .thickness = hides, .kind = .smoke });
}

fn puff(new: gpu.Puff) void {
    const shared = (canvas() orelse return).shared;
    const place = shared.takePlace(.puffs, &shared.puffs, &shared.puff_count) orelse return;
    place.* = new;
}

/// From farther away than so many times its reach, what a light shines on is only a few pixels.
const seen_from = 20;

pub fn light(at: Vec3, width: f64, reach: f64, color: Vec3) void {
    const shared = (canvas() orelse return).shared;
    // There is only so much room for lights, and that is for those that somebody sees.
    const far = math.length(@as(math.V3, @floatCast(at)) - @as(math.V3, shared.camera.position));
    if (far > reach * seen_from) return;
    const place = shared.takePlace(.flashes, &shared.flashes, &shared.flash_count) orelse return;
    place.* = .{
        .position = near(at),
        .reach = @floatCast(reach),
        .color = near(color),
        .radius = 0.05,
        .width = @floatCast(width),
    };
}

fn near(place: Vec3) [3]f32 {
    return @as(math.V3, @floatCast(place));
}

pub fn sky(sun: anytype, dust: f64) void {
    const to = canvas() orelse return;
    to.shared.sky = .{ @floatCast(sun.yaw), @floatCast(sun.pitch), @floatCast(std.math.clamp(dust, 0, 1)) };
}

pub fn ground(color: Vec3) void {
    const to = canvas() orelse return;
    to.shared.ground = @as(math.V3, @floatCast(color));
}

const daylight = 6500;

pub fn film(chosen: anytype, white: f64, speed: f64) void {
    const to = canvas() orelse return;
    to.shared.white = @floatCast(std.math.clamp(white, 4000, 25000));
    to.shared.film_speed = @floatCast(@max(speed, 0));
    to.shared.film = switch (chosen) {
        inline else => |known| @field(Film, @tagName(known)),
    };
}
