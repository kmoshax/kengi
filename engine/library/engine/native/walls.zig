//! What stops movement and rays.
const math = @import("math");
const physics = @import("physics");
const Solids = @import("scene").Solids;
const work = @import("work.zig");

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// What the libraries of this game have put into the world.
const added = found: {
    var found: []const type = &.{};
    for (@import("root").libraries) |library| {
        if (@hasDecl(library, "PartOfWorld")) found = found ++ .{library.PartOfWorld};
    }
    break :found found;
};

/// The map, and everything that was added to it.
const World = @Tuple(types: {
    var types: []const type = &.{Solids};
    for (added) |Part| types = types ++ .{@TypeOf(Part.now())};
    break :types types;
});

/// The match is new, or goes on with what the program before this one had.
pub fn begin(is_new: bool) void {
    inline for (added) |Part| Part.begin(is_new);
}

fn all() World {
    const shared = work.shared;
    var world: World = undefined;
    world[0] = .{ .list = shared.solids[0..shared.solid_count], .planes = shared.planes[0..shared.plane_count] };
    inline for (added, 1..) |Part, index| world[index] = Part.now();
    return world;
}

pub fn slide(from: Place, speed: Place, dt: f64, size: Place, step: f64) struct { Place, Place, bool } {
    const moved = physics.slide(all(), @floatCast(from), @floatCast(speed), @floatCast(size), @floatCast(step), @floatCast(dt));
    return .{ @as(math.V3, moved.position), @as(math.V3, moved.velocity), moved.grounded };
}

pub fn distanceToWall(from: Place, along: Place, reach: f64) f64 {
    return physics.ray(all(), @floatCast(from), @floatCast(along), @floatCast(reach));
}

pub fn distanceToBox(from: Place, along: Place, center: Place, size: Place) ?f64 {
    return physics.rayBox(@floatCast(from), @floatCast(along), @floatCast(center), @floatCast(size)) orelse null;
}

/// The way out of the wall that is hit there, if it is flat all around the place.
pub fn flatSide(at: Place, along: Place, width: f64) ?math.V3 {
    const world = all();
    const place: math.V3 = @floatCast(at);
    const way: math.V3 = math.normalize(@as(math.V3, @floatCast(along)));
    const aside = math.normalize(math.cross(way, if (@abs(way[1]) > 0.9) .{ 1, 0, 0 } else .{ 0, 1, 0 }));
    const above = math.cross(aside, way);

    const in_front = place - way * math.splat(0.2);
    const first = hitFrom(world, in_front, way) orelse return null;
    const second = hitFrom(world, in_front + aside * math.splat(0.01), way) orelse return null;
    const third = hitFrom(world, in_front + above * math.splat(0.01), way) orelse return null;
    const side = math.normalize(math.cross(second - first, third - first));
    const out = if (math.dot(side, way) > 0) -side else side;

    const across = math.normalize(math.cross(out, if (@abs(out[1]) > 0.9) .{ 1, 0, 0 } else .{ 0, 1, 0 }));
    const upward = math.cross(across, out);
    const reach = math.splat(@as(f32, @floatCast(width)) * 0.5);
    for ([_]math.V3{ across, -across, upward, -upward }) |toward| {
        const from = place + toward * reach + out * math.splat(0.05);
        const is_level = @abs(physics.ray(world, from, -out, 0.1) - 0.05) < 0.005;
        if (!is_level) return null;
    }
    return out;
}

fn hitFrom(world: World, from: math.V3, way: math.V3) ?math.V3 {
    const reach = 0.4;
    const far = physics.ray(world, from, way, reach);
    return if (far < reach) from + way * math.splat(far) else null;
}

pub fn placeOnMap(number: i64) Place {
    const places = work.shared.places[0..work.shared.place_count];
    if (places.len == 0) return .{ 0, 2, 0 };
    return @as(math.V3, places[@intCast(@mod(number, @as(i64, @intCast(places.len))))].position);
}

pub fn noise(point: Place) f64 {
    return math.noise(@floatCast(point));
}
