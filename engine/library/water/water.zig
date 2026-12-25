//! Water for games. The engine's piece `water` knows its waves, and draws it.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const piece = @import("water");
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

const Wanted = struct { level: f32, waves: f32, color: V3, sight: f32, reach: *const fn (x: f64, z: f64) f64 };
var wanted: ?Wanted = null;

pub fn water(level: f64, waves: f64, color: Place, sight: f64, reach: anytype) Water {
    if (wanted != null) @panic("a game has only one water");
    const Asking = struct {
        var asked: @TypeOf(reach) = undefined;

        fn at(x: f64, z: f64) f64 {
            return asked.run(.{ x, z });
        }
    };
    Asking.asked = reach;
    wanted = .{ .level = @floatCast(level), .waves = @floatCast(waves), .color = brightnessOf(@floatCast(color)), .sight = @floatCast(sight), .reach = Asking.at };
    return .{};
}

/// Colours are written as they look on a screen. Light calculates with how bright they are.
fn brightnessOf(color: V3) V3 {
    var bright: [3]f32 = color;
    for (&bright) |*part| part.* = std.math.pow(f32, part.*, 2.2);
    return bright;
}

fn share() *piece.Share {
    return &engine.shared.*.pieces.water;
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn begin(_: bool) void {
        const new = wanted orelse return;
        const known = share();
        known.* = .{
            .is_there = true,
            .level = new.level,
            .color = new.color,
            .thickness = piece.Share.thicknessOf(new.color, new.sight),
            .waves = .init(new.waves),
            .reach = undefined,
        };
        for (0..piece.layout.reach_side) |row| for (0..piece.layout.reach_side) |column| {
            const x, const z = @as([2]f32, piece.Reach.place(column, row));
            known.reach.set(column, row, @floatCast(new.reach(x, z)));
        };
    }
};

pub const Water = struct {
    const Self = @This();

    pub fn depth(_: Self, place: Place) f64 {
        const near: V3 = @floatCast(place);
        const lowest: V3 = .{ near[0], @min(near[1], share().level - 0.01), near[2] };
        if (engine.shared.*.isDry(lowest)) return 0;
        return @max(0, share().surface(near, engine.clock()).height - near[1]);
    }

    pub fn flow(_: Self, place: Place) Place {
        return share().surface(@floatCast(place), engine.clock()).flow;
    }

    pub fn risen(_: Self, place: Place) f64 {
        const near: V3 = @floatCast(place);
        return share().surface(near, engine.shared.*.clock_ahead).height - share().surface(near, engine.clock()).height;
    }
};
