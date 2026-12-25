//! Marks that stay on the walls. They are only something to look at, so each computer remembers its own.
const math = @import("math");
const drawing = @import("drawing.zig");
const walls = @import("walls.zig");
const work = @import("work.zig");

const Place = @Vector(3, f64);

pub fn begin() void {
    work.shared.mark_count = 0;
}

/// A game says it in every picture for as long as the shot can be seen, and the mark is made only once.
pub fn leaveMark(at: Place, along: Place, width: f64, color: Place) void {
    const shared = (drawing.canvas() orelse return).shared;
    const place: [3]f32 = @as(math.V3, @floatCast(at));
    for (shared.leftMarks()) |mark| {
        if (@reduce(.And, @as(math.V3, mark.at) == @as(math.V3, place))) return;
    }

    const away = walls.flatSide(at, along, width) orelse return;
    shared.marks[shared.mark_count % shared.marks.len] = .{ .at = place, .width = @floatCast(width), .away = away, .color = @as(math.V3, @floatCast(color)) };
    shared.mark_count += 1;
}
