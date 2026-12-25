//! Writes down what the engine should draw.
const std = @import("std");
const math = @import("math");
const Shared = @import("bridge").Shared;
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
    shared.body_count = 0;
    shared.panel_count = 0;
    shared.sky = .{ 0, 9, 1 };
    shared.ground = .{ 0.62, 0.54, 0.43 };
}

pub fn camera(eye: Vec3, look: anytype) void {
    const to = canvas() orelse return;
    to.shared.camera = .{ .position = @as(math.V3, @floatCast(eye)), .yaw = @floatCast(look.yaw), .pitch = @floatCast(look.pitch) };
}

pub fn box(at: Vec3, size: Vec3, color: Vec3, facing: anytype) void {
    const to = canvas() orelse return;
    to.shared.box(@floatCast(at), @floatCast(size), @floatCast(facing.yaw), @floatCast(facing.pitch), @floatCast(color));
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

pub fn sky(sun: anytype, dust: f64) void {
    const to = canvas() orelse return;
    to.shared.sky = .{ @floatCast(sun.yaw), @floatCast(sun.pitch), @floatCast(std.math.clamp(dust, 0, 1)) };
}

pub fn ground(color: Vec3) void {
    const to = canvas() orelse return;
    to.shared.ground = @as(math.V3, @floatCast(color));
}
