//! Tells the engine where to draw which shape.
const std = @import("std");
const math = @import("math");
const anglesOf = @import("blend.zig").anglesOf;
const canvas = @import("drawing.zig").canvas;
const Shared = @import("bridge").Shared;
const Shown = std.meta.Elem(@FieldType(@FieldType(@FieldType(Shared, "pieces"), "shapes"), "shown"));
const most_still = 128 * 64;

/// So many that stay where they are the engine knows.
var told: ?i64 = null;
/// Which of those is being drawn.
var still_number: ?u32 = null;

/// The world may be another one.
pub fn begin() void {
    told = null;
}

pub fn drawStill(count: i64, gone: [128]i64, draw: anytype) void {
    const to = canvas() orelse return;
    const still = &to.shared.pieces.shapes.still;
    if (still.is_shown) std.debug.panic("a game asks for shapes that stay where they are in one place, and this is the second", .{});

    if (told != count) {
        if (count > most_still) std.debug.panic("there can be {d} shapes that stay where they are, and not {d}", .{ most_still, count });
        still.count = 0;
        still.telling +%= 1;
        for (0..@intCast(count)) |number| {
            still_number = @intCast(number);
            draw.run(.{@as(i64, @intCast(number))});
        }
        still_number = null;
        told = count;
    }
    still.gone = @bitCast(gone);
    still.is_shown = true;
}

pub fn drawShape(shape: anytype, at: @Vector(3, f64), facing: anytype, dye: @Vector(3, f64), is_in_front: bool, finest: f64, coarsest: f64) void {
    const to = canvas() orelse return;
    const shapes = &to.shared.pieces.shapes;
    const place = placeFor(to.shared) orelse return;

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
        .finest = @floatCast(finest),
        .coarsest = @floatCast(coarsest),
    };
}

fn placeFor(shared: *Shared) ?*Shown {
    const shapes = &shared.pieces.shapes;
    const number = still_number orelse return shared.takePlace(.shapes, &shapes.shown, &shapes.shown_count);
    const place = shared.takePlace(.shapes, &shapes.still.list, &shapes.still.count) orelse return null;
    shapes.still.numbers[shapes.still.count - 1] = number;
    return place;
}

/// The renderer has those of the map after those from files.
fn placeOf(number: i64, from_files: u32, of_map: u32) u32 {
    const is_of_map = number < 0;
    const own: u64 = @intCast(if (is_of_map) -1 - number else number);
    const count = if (is_of_map) of_map else from_files;
    if (own >= count) std.debug.panic("the game draws shape {d}, and there are {d} in files and {d} in the map", .{ number, from_files, of_map });
    return @intCast(if (is_of_map) from_files + own else own);
}
