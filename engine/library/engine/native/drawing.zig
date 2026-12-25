//! Writes down what the engine should draw.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const Film = @import("bridge").Film;
const Shared = @import("bridge").Shared;
const anglesOf = @import("blend.zig").anglesOf;
const work = @import("work.zig");

const Vec2 = @Vector(2, f64);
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
    shared.clearPieces();
    shared.sounds.clear();
    shared.panel_count = 0;
    shared.puff_count = 0;
    shared.flash_count = 0;
    shared.sky = .{ 0, 9, 0.1 };
    shared.ground = .{ 0.17, 0.16, 0.12 };
    shared.film = .natural;
}

pub fn camera(eye: Vec3, look: anytype, view: f64) void {
    const to = canvas() orelse return;
    to.shared.camera = .{ .position = @as(math.V3, @floatCast(eye)), .yaw = @floatCast(look.yaw), .pitch = @floatCast(look.pitch), .view = @floatCast(view) };
}

pub fn box(at: Vec3, size: Vec3, color: Vec3, facing: anytype) void {
    const to = canvas() orelse return;
    to.shared.box(@floatCast(at), @floatCast(size), anglesOf(facing), @floatCast(color));
}

pub fn panel(at: Vec2, size: Vec2, color: Vec3) void {
    const shared = (canvas() orelse return).shared;
    if (shared.panel_count == shared.panels.len) return;
    shared.panels[shared.panel_count] = .{
        .center = @as(math.V2, @floatCast(at)),
        .size = @as(math.V2, @floatCast(size)),
        .color = @as(math.V3, @floatCast(color)),
    };
    shared.panel_count += 1;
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
    if (shared.puff_count == shared.puffs.len) return;
    shared.puffs[shared.puff_count] = new;
    shared.puff_count += 1;
}

pub fn light(at: Vec3, reach: f64, color: Vec3) void {
    const shared = (canvas() orelse return).shared;
    if (shared.flash_count == shared.flashes.len) return;
    shared.flashes[shared.flash_count] = .{ .position = near(at), .reach = @floatCast(reach), .color = near(color), .radius = 0.05 };
    shared.flash_count += 1;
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

pub fn film(chosen: anytype) void {
    const to = canvas() orelse return;
    to.shared.film = switch (chosen) {
        inline else => |known| @field(Film, @tagName(known)),
    };
}
