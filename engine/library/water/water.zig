//! Water for games. The engine's piece `water` knows its waves, and draws it.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const movers = @import("movers.zig");
const piece = @import("water");
const splashes = @import("splashes.zig");
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Kilograms in a cubic metre of the sea.
const salty = 1025;

/// What the game said about its sea, and about the water with each name on the map.
var sea: @FieldType(piece.Wanted, "sea") = null;
var kinds: [16]Kind = undefined;
var kind_count: usize = 0;
var tide_room: [piece.most_tides]piece.Tide = undefined;

const Kind = struct {
    name_room: [12]u8 = @splat(0),
    look: piece.Look,

    fn isOf(self: *const Kind, water_on_map: *const OnMap) bool {
        return std.mem.eql(u8, &self.name_room, &water_on_map.name);
    }
};
const OnMap = @typeInfo(@TypeOf(engine.shared.*.pieces.map.waters.items)).array.child;

pub fn water(level: f64, waves: f64, color: Place, sight: f64, ground: anytype, tides: anytype) Water {
    if (sea != null) @panic("a game has only one sea");
    const Asking = struct {
        var asked: @TypeOf(ground) = undefined;

        fn at(x: f64, z: f64) f64 {
            return asked.run(.{ x, z });
        }
    };
    Asking.asked = ground;
    if (tides.items.len > tide_room.len) @panic("a sea has at most 32 tides");
    for (tide_room[0..tides.items.len], tides.items) |*own, tide| own.* = .{ .at = @floatCast(tide.at), .rise = @floatCast(tide.rise) };
    sea = .{ .ground = Asking.at, .look = lookOf(level, waves, color, sight), .tides = tide_room[0..tides.items.len] };
    return .{};
}

pub fn waterOnMap(name: anytype, waves: f64, color: Place, sight: f64) Water {
    const letters = name.slice();
    if (kind_count == kinds.len) @panic("the game names too many kinds of water");
    const kind = &kinds[kind_count];
    kind.* = .{ .look = lookOf(0, waves, color, sight) };
    if (letters.len > kind.name_room.len) @panic("a name on the map has at most 12 letters");
    @memcpy(kind.name_room[0..letters.len], letters);
    kind_count += 1;
    return .{};
}

fn lookOf(level: f64, waves: f64, color: Place, sight: f64) piece.Look {
    return .{
        .level = @floatCast(level),
        .height = @floatCast(waves),
        .color = engine.brightnessOf(@floatCast(color)),
        .sight = @floatCast(sight),
    };
}

/// Every water of the map that the game has named.
fn poolsOnMap(room: *[piece.most_pools]piece.Pool) []const piece.Pool {
    var count: usize = 0;
    for (engine.shared.*.pieces.map.waters.all()) |*on_map| {
        for (kinds[0..kind_count]) |*kind| {
            if (!kind.isOf(on_map)) continue;
            room[count] = .{ .low = on_map.low, .high = on_map.high, .look = kind.look };
            room[count].look.level = on_map.high[1];
            count += 1;
            break;
        }
    }
    return room[0..count];
}

fn share() *piece.Share {
    return &engine.shared.*.pieces.water;
}

/// Whether there is no water, or something keeps it out there. Above the calm surface nobody knows, so that is asked just below it.
pub fn isDry(place: V3, clock: f64) bool {
    if (!share().is_there) return true;
    const look = share().lookAt(place) orelse return true;
    return engine.shared.*.isDry(.{ place[0], @min(place[1], share().levelOf(look, place, clock) - 0.01), place[2] });
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    /// Waves lift and slow down whoever wades, so the wakes of everybody belong to the match.
    pub const Memory = struct { pushes: piece.Pushes, movers: movers.All };

    /// Whoever runs the match knows everybody at every tick. Others only know what they see, and that is what their waves come from.
    var runs_the_match = false;

    pub fn begin(is_new: bool) void {
        var room: [piece.most_pools]piece.Pool = undefined;
        const wanted: piece.Wanted = .{ .sea = sea, .pools = poolsOnMap(&room) };
        if (sea == null and wanted.pools.len == 0) {
            share().is_there = false;
            return;
        }
        if (!share().isMade(wanted)) share().make(wanted);
        if (is_new) {
            share().pushes.clear();
            share().spared = .{};
        }
        movers.movers = @splat(.{});
        splashes.forget();
    }

    pub fn remember() Memory {
        return .{ .pushes = share().pushes, .movers = movers.movers };
    }

    pub fn recall(memory: Memory) void {
        share().pushes = memory.pushes;
        movers.movers = memory.movers;
    }

    pub fn step(_: f32) void {
        if (!share().is_there) return;
        runs_the_match = true;
        movers.follow(share(), engine.shared.*.clock);
    }

    pub fn fluid(place: V3) ?engine.Fluid {
        const clock = engine.shared.*.clock;
        if (isDry(place, clock)) return null;
        const surface = share().surface(place, clock);
        return .{ .surface = .{ place[0], surface.height, place[2] }, .away = surface.away, .flow = surface.flow, .density = salty };
    }

    pub fn show() void {
        if (share().is_there and !runs_the_match) movers.follow(share(), engine.shared.*.clock_ahead);
    }
};

pub const Water = struct {
    const Self = @This();

    pub fn depth(_: Self, place: Place) f64 {
        const near: V3 = @floatCast(place);
        if (isDry(near, engine.clock())) return 0;
        return @max(0, share().surfaceOfWaves(near, engine.clock()).height - near[1]);
    }

    pub fn distance(_: Self, from: Place, along: Place, reach: f64) ?f64 {
        const eye: V3 = @floatCast(from);
        const way: V3 = @floatCast(along);
        if (!share().is_there or way[1] >= 0) return null;

        var nearest: ?f32 = null;
        if (share().has_sea) nearest = distanceTo(&share().look, eye, way);
        for (share().allPools()) |*pool| {
            const far = distanceTo(&pool.look, eye, way) orelse continue;
            if (nearest == null or far < nearest.?) nearest = far;
        }
        const far = nearest orelse return null;
        return if (far <= reach) far else null;
    }

    /// Along a way that goes down, to the waves of the one water that has this look.
    fn distanceTo(look: *const piece.Look, eye: V3, way: V3) ?f32 {
        const under: V3 = .{ 0, 0.01, 0 };
        var level = share().levelOf(look, eye, engine.clock());
        for (0..3) |_| {
            const place = eye + way * math.splat((level - eye[1]) / way[1]) - under;
            if (share().lookAt(place) != look or isDry(place, engine.clock())) return null;
            level = share().surface(place, engine.clock()).height;
        }
        return if (eye[1] > level) (level - eye[1]) / way[1] else null;
    }

    pub fn spare(_: Self, around: Place, within: f64, steep: f64) void {
        share().spared = .{ .middle = .{ @floatCast(around[0]), @floatCast(around[2]) }, .within = @floatCast(within), .steep = @floatCast(steep) };
    }

    pub fn splash(_: Self, place: Place, age: f64, wide: f64, speed: f64) void {
        const near: V3 = @floatCast(place);
        if (isDry(near, engine.clock())) return;
        splashes.add(share(), near, @floatCast(age), @floatCast(wide), @floatCast(speed), engine.shared.*.clock_ahead);
    }

    pub fn flow(_: Self, place: Place) Place {
        const near: V3 = @floatCast(place);
        return if (isDry(near, engine.clock())) @splat(0) else share().surfaceOfWaves(near, engine.clock()).flow;
    }

    pub fn risen(_: Self, place: Place) f64 {
        const near: V3 = @floatCast(place);
        if (isDry(near, engine.clock())) return 0;
        return share().surface(near, engine.shared.*.clock_ahead).height - share().surface(near, engine.clock()).height;
    }
};
