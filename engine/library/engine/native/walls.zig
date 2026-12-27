//! What stops movement and rays.
//!
//! A library puts something into the world with a struct `PartOfWorld`:
//!
//!   begin(is_new)          the match is new, or goes on with what the program before this one had
//!
//! and, when it needs them:
//!
//!   now()                  what of it stops others, as `physics` wants to ask it
//!   is_entities            what is there are entities
//!   walked(Walk) V3        somebody has moved among all this. Gives how fast that goes on which was in their way
//!   carries(feet) ?V3      how fast that goes on which somebody stands with those feet
//!   heavies(low, high, *Heavies)  what of it may be bumped into between these corners, and pushed by that
//!   jolted(Heavy)          somebody has bumped into one of those, so it goes `faster` now
//!   changed(low, high)     something was put there or taken away between these corners
//!   step(seconds)          every entity has had its update
//!   fluid(place)           what anything swims in there, if there is something
//!   show()                 the engine wants to know what is in the picture
//!   Memory                 all that it remembers from tick to tick and no entity says, as plain data. `remember() Memory` gives it, and
//!                          `recall(Memory)` comes after `begin` when a program goes on where another one was
const math = @import("math");
const physics = @import("physics");
const Solids = @import("scene").Solids;
const anglesOf = @import("blend.zig").anglesOf;
const work = @import("work.zig");
const V3 = math.V3;

pub const Fluid = physics.Fluid;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Somebody's way through one tick. `wanted` and `got` are how fast they were going before and after.
pub const Walk = struct { to: V3, size: V3, wanted: V3, got: V3, seconds: f32 };

const libraries = @import("root").libraries;

/// What the libraries of this game have put into the world.
pub const added = partsOfWorld(.all);

/// What of it stops others, and what of that is no entity.
const solid = partsOfWorld(.solid);
const lasting = partsOfWorld(.lasting);

fn partsOfWorld(comptime which: enum { all, solid, lasting }) []const type {
    var found: []const type = &.{};
    for (libraries) |library| {
        if (!@hasDecl(library, "PartOfWorld")) continue;
        const Part = library.PartOfWorld;
        const is_entities = @hasDecl(Part, "is_entities") and Part.is_entities;
        const is_wanted = switch (which) {
            .all => true,
            .solid => @hasDecl(Part, "now"),
            .lasting => @hasDecl(Part, "now") and !is_entities,
        };
        if (is_wanted) found = found ++ .{Part};
    }
    return found;
}

/// The map, and everything that was added to it.
fn World(comptime parts: []const type) type {
    var types: []const type = &.{Solids};
    for (parts) |Part| types = types ++ .{@TypeOf(Part.now())};
    return @Tuple(types);
}

fn worldOf(comptime parts: []const type) World(parts) {
    var world: World(parts) = undefined;
    world[0] = work.shared.pieces.map.walls();
    inline for (parts, 1..) |Part, index| world[index] = Part.now();
    return world;
}

/// All that moves in there and can be pushed.
pub fn heaviesBetween(low: V3, high: V3, found: *physics.Heavies) void {
    inline for (added, 0..) |Part, number| if (@hasDecl(Part, "heavies")) {
        const first = found.count;
        Part.heavies(low, high, found);
        for (found.all()[first..]) |*heavy| heavy.part = number;
    };
}

/// For each of those that somebody has bumped into. Only whoever decides may say so.
pub fn jolt(heavies: []const physics.Heavy) void {
    if (work.isGuess()) return;
    for (heavies) |heavy| {
        inline for (added, 0..) |Part, number| if (@hasDecl(Part, "jolted")) {
            if (heavy.part == number) Part.jolted(heavy);
        };
    }
}

pub fn speedBelow(feet: V3) V3 {
    inline for (added) |Part| if (@hasDecl(Part, "carries")) {
        if (Part.carries(feet)) |speed| return speed;
    };
    return @splat(0);
}

/// All that stops others and is moved by somebody else than this one.
pub fn movedByOthers(comptime Own: type) World(movedBesides(Own)) {
    return worldOf(movedBesides(Own));
}

fn movedBesides(comptime Own: type) []const type {
    comptime {
        var found: []const type = &.{};
        for (solid) |Part| {
            const is_entities = @hasDecl(Part, "is_entities") and Part.is_entities;
            if (is_entities and Part != Own) found = found ++ .{Part};
        }
        return found;
    }
}

/// Everything but entities.
pub fn withoutEntities() World(lasting) {
    return worldOf(lasting);
}

/// What anything swims in there.
pub fn fluidAt(place: V3) ?physics.Fluid {
    inline for (added) |Part| if (@hasDecl(Part, "fluid")) {
        if (Part.fluid(place)) |found| return found;
    };
    return null;
}

pub fn begin(is_new: bool) void {
    inline for (added) |Part| Part.begin(is_new);
}

pub fn changed(low: V3, high: V3) void {
    tell("changed", .{ low, high });
}

pub fn step(seconds: f32) void {
    tell("step", .{seconds});
}

pub fn show() void {
    work.shared.thing_count = 0;
    tell("show", .{});
}

fn tell(comptime what: []const u8, given: anytype) void {
    inline for (added) |Part| if (@hasDecl(Part, what)) @call(.auto, @field(Part, what), given);
}

pub fn slide(from: Place, speed: Place, dt: f64, size: Place, highest_step: f64) struct { Place, Place, bool } {
    const wanted: V3 = @floatCast(speed);
    const moved = physics.slide(worldOf(solid), @floatCast(from), wanted, @floatCast(size), @floatCast(highest_step), @floatCast(dt));
    const walk: Walk = .{ .to = moved.position, .size = @floatCast(size), .wanted = wanted, .got = moved.velocity, .seconds = @floatCast(dt) };
    var velocity: V3 = moved.velocity;
    inline for (added) |Part| if (@hasDecl(Part, "walked")) {
        velocity += Part.walked(walk);
    };
    return .{ @as(V3, moved.position), velocity, moved.grounded };
}

pub fn hasRoom(at: Place, size: Place) bool {
    return physics.hasRoom(worldOf(solid), @floatCast(at), @floatCast(size));
}

pub fn distanceToWall(from: Place, along: Place, reach: f64) f64 {
    return physics.ray(worldOf(solid), @floatCast(from), @floatCast(along), @floatCast(reach));
}

/// How far away a wall is, the way out of it, and what it is made of, in the words of the game.
pub fn wallOnWay(from: Place, along: Place, reach: f64, unknown: anytype) ?struct { f64, Place, @TypeOf(unknown) } {
    const hit = physics.hit(withoutEntities(), @floatCast(from), @floatCast(along), @floatCast(reach)) orelse return null;
    const stuff = switch (hit.stuff) {
        _ => unknown,
        inline else => |known| @field(@TypeOf(unknown), @tagName(known)),
    };
    return .{ hit.distance, @as(V3, hit.out), stuff };
}

pub fn distanceToBox(from: Place, along: Place, box: anytype) ?f64 {
    const back = math.rotation.back(math.rotation.ofAngles(anglesOf(box.facing)));
    const start = math.rotation.turn(back, @floatCast(from - box.center));
    const way = math.rotation.turn(back, @floatCast(along));
    return physics.rayBox(start, way, @splat(0), @floatCast(box.size)) orelse null;
}

/// The way out of the wall that is hit there, if it is flat all around the place. Entities are no walls: they move.
pub fn flatSide(at: Place, along: Place, width: f64) ?math.V3 {
    const world = withoutEntities();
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

fn hitFrom(world: anytype, from: math.V3, way: math.V3) ?math.V3 {
    const reach = 0.4;
    const far = physics.ray(world, from, way, reach);
    return if (far < reach) from + way * math.splat(far) else null;
}

/// In quick.zig, beside the libraries.
extern fn kengi_noise(x: f32, y: f32, z: f32, octaves: u32) f32;

pub fn noise(point: Place, octaves: i64) f64 {
    if (octaves < 1 or octaves > math.most_octaves) @panic("noise has 1 to 8 octaves");
    return kengi_noise(@floatCast(point[0]), @floatCast(point[1]), @floatCast(point[2]), @intCast(octaves));
}
