//! Tells the engine where to draw which shape.
const std = @import("std");
const math = @import("math");
const anglesOf = @import("blend.zig").anglesOf;
const canvas = @import("drawing.zig").canvas;

pub fn drawShape(shape: anytype, at: @Vector(3, f64), facing: anytype, is_in_front: bool) void {
    const to = canvas() orelse return;
    const shapes = &to.shared.pieces.shapes;
    if (shape.number >= shapes.count + to.shared.pieces.map.loose.count) std.debug.panic("the game draws shape {d}, and the engine was given {d} with --shapes", .{ shape.number, shapes.count });
    if (shapes.shown_count == shapes.shown.len) return;

    const angles = anglesOf(facing);
    shapes.shown[shapes.shown_count] = .{
        .shape = @intCast(shape.number),
        .painter = to.painter,
        .at = @as(math.V3, @floatCast(at)),
        .yaw = angles.yaw,
        .pitch = angles.pitch,
        .roll = angles.roll,
        .is_in_front = is_in_front,
    };
    shapes.shown_count += 1;
}
