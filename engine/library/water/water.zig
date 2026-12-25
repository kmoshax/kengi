//! Water for games. The engine's piece `water` knows its waves, and draws it.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const movers = @import("movers.zig");
const piece = @import("water");
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Kilograms in a cubic metre of the sea.
const salty = 1025;

const Wanted = struct { look: piece.Look, ground: piece.Coast.Ground };
var wanted: ?Wanted = null;

pub fn water(level: f64, waves: f64, color: Place, sight: f64, ground: anytype) Water {
    if (wanted != null) @panic("a game has only one water");
    const Asking = struct {
        var asked: @TypeOf(ground) = undefined;

        fn at(x: f64, z: f64) f64 {
            return asked.run(.{ x, z });
        }
    };
    Asking.asked = ground;
    wanted = .{ .ground = Asking.at, .look = .{
        .level = @floatCast(level),
        .height = @floatCast(waves),
        .color = engine.brightnessOf(@floatCast(color)),
        .sight = @floatCast(sight),
    } };
    return .{};
}

fn share() *piece.Share {
    return &engine.shared.*.pieces.water;
}

/// Whether something keeps the water out there. Above the calm surface nobody knows, so that is asked just below it.
pub fn isDry(place: V3) bool {
    return engine.shared.*.isDry(.{ place[0], @min(place[1], share().look.level - 0.01), place[2] });
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    /// Whoever runs the match knows everybody at every tick. Others only know what they see, and that is what their waves come from.
    var runs_the_match = false;

    pub fn begin(is_new: bool) void {
        const new = wanted orelse return;
        if (!share().isMade(new.look, new.ground)) share().make(new.look, new.ground);
        if (is_new) share().pushes.clear();
        movers.forget();
    }

    pub fn step(_: f32) void {
        if (wanted == null) return;
        runs_the_match = true;
        movers.follow(share(), engine.shared.*.clock);
    }

    pub fn fluid(place: V3) ?engine.Fluid {
        if (wanted == null or isDry(place)) return null;
        const surface = share().surface(place, engine.shared.*.clock);
        return .{ .surface = .{ place[0], surface.height, place[2] }, .away = surface.away, .flow = surface.flow, .density = salty };
    }

    pub fn show() void {
        if (wanted != null and !runs_the_match) movers.follow(share(), engine.shared.*.clock_ahead);
    }
};

pub const Water = struct {
    const Self = @This();

    pub fn depth(_: Self, place: Place) f64 {
        const near: V3 = @floatCast(place);
        if (isDry(near)) return 0;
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
