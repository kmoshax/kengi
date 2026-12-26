//! Marks for games. The engine's piece `marks` draws them.
const engine = @import("engine");
const math = @import("math");
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// A game says it in every picture for as long as it goes on, and the mark is made only once.
pub fn leave(look: anytype, at: Place, along: Place, width: f64, color: Place) void {
    const canvas = engine.canvas() orelse return;
    const share = &canvas.shared.pieces.marks;
    const place: [3]f32 = @as(V3, @floatCast(at));
    if (share.has(place)) return;

    const away = engine.flatSide(at, along, width) orelse return;
    share.add(.{
        .at = place,
        .width = @floatCast(width),
        .away = away,
        .look = @intCast(look.number),
        .color = @as(V3, @floatCast(color)),
    });
}

pub const PartOfWorld = struct {
    pub fn begin(is_new: bool) void {
        const share = &engine.shared.*.pieces.marks;
        share.is_wanted = true;
        if (is_new) share.count = 0;
    }
};
