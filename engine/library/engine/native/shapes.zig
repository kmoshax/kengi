//! Tells the engine where to draw which shape.
const std = @import("std");
const math = @import("math");
const anglesOf = @import("blend.zig").anglesOf;
const canvas = @import("drawing.zig").canvas;

pub fn drawShape(shape: anytype, at: @Vector(3, f64), facing: anytype, dye: @Vector(3, f64), is_in_front: bool) void {
    const to = canvas() orelse return;
    const shapes = &to.shared.pieces.shapes;
    const place = to.shared.takePlace(.shapes, &shapes.shown, &shapes.shown_count) orelse return;

    const angles = anglesOf(facing);
    place.* = .{
        .shape = placeOf(shape.number, shapes.count, to.shared.pieces.map.loose.count),
        .painter = to.painter,
        .at = @as(math.V3, @floatCast(at)),
        .yaw = angles.yaw,
        .pitch = angles.pitch,
        .roll = angles.roll,
        .dye = @as(math.V3, @floatCast(dye)),
        .is_in_front = is_in_front,
    };
}

/// The renderer has those of the map after those from files.
fn placeOf(number: i64, from_files: u32, of_map: u32) u32 {
    const is_of_map = number < 0;
    const own: u64 = @intCast(if (is_of_map) -1 - number else number);
    const count = if (is_of_map) of_map else from_files;
    if (own >= count) std.debug.panic("the game draws shape {d}, and there are {d} in files and {d} in the map", .{ number, from_files, of_map });
    return @intCast(if (is_of_map) from_files + own else own);
}
