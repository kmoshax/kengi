//! Who is near, without asking everybody.
//!
//! The first who wants to know it in a tick gathers all entities that have `bounds`, where they were when the tick began. Those who look
//! at an older world get another crowd of that one.
const std = @import("std");
const core = @import("core");
const physics = @import("physics");
const things = @import("things.zig");
const work = @import("work.zig");
const worlds = @import("world.zig");
const At = things.At;
const Entity = worlds.Entity;
const World = worlds.World;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// So far somebody may have gone since the tick began, in metres.
const slack = 1;

/// In quick.zig, beside the libraries.
extern fn kengi_gather(crowd: *physics.Crowd) void;
extern fn kengi_near(crowd: *physics.Crowd, place: *const [3]f32, reach: f32) void;
extern fn kengi_on_way(crowd: *physics.Crowd, from: *const [3]f32, along: *const [3]f32, reach: f32) void;

const Known = struct {
    world: *const World,
    /// Who they are, in the order of `Entity.all`.
    list: []const At,
    crowd: physics.Crowd,
};

var known: std.ArrayList(Known) = .empty;
/// Whoever came since the tick began.
var newcomers: std.ArrayList(At) = .empty;
var is_gathering = false;

/// Before each command of the engine. What was known is gone with the memory of the last one.
pub fn begin() void {
    known = .empty;
    newcomers = .empty;
}

pub fn came(at: At) void {
    newcomers.append(core.memory.*, at) catch noMemory();
}

/// Everybody whose `bounds` were nearer to a place than `reach` when the tick began.
pub fn nearTo(place: Place, reach: f64) core.List(Entity) {
    const all = everybodyIn(work.current.others);
    kengi_near(&all.crowd, &@as(@Vector(3, f32), @floatCast(place)), @floatCast(@max(0, reach)));
    return foundIn(all);
}

/// Everybody who may stand on this way now.
pub fn mayBeOnWay(from: Place, along: Place, reach: f64) core.List(Entity) {
    const all = everybodyIn(work.current.others);
    kengi_on_way(&all.crowd, &@as(@Vector(3, f32), @floatCast(from)), &@as(@Vector(3, f32), @floatCast(along)), @floatCast(reach));
    var found = foundIn(all);
    for (newcomers.items) |at| if (at.isThere()) found.append(.of(at));
    return found;
}

fn foundIn(all: *const Known) core.List(Entity) {
    var found: core.List(Entity) = .{};
    for (all.crowd.found[0..all.crowd.found_count]) |number| {
        const at = all.list[number];
        if (at.isThere()) found.append(.of(at));
    }
    return found;
}

fn everybodyIn(world: *World) *Known {
    const wanted = if (world == work.now) work.before else world;
    for (known.items) |*other| if (other.world == wanted) return other;
    if (is_gathering) @panic("the bounds of somebody may not depend on who is near");
    is_gathering = true;
    defer is_gathering = false;

    const all = known.addOne(core.memory.*) catch noMemory();
    all.* = gathered(wanted) catch noMemory();
    kengi_gather(&all.crowd);
    return all;
}

fn gathered(world: *World) !Known {
    const asker = work.current;
    defer work.current = asker;
    work.current.own = world;
    work.current.others = world;

    const memory = core.memory.*;
    var list: std.ArrayList(At) = .empty;
    var members: std.ArrayList(physics.Member) = .empty;
    inline for (worlds.things) |Thing| {
        const pool = world.pool(Thing);
        for (&pool.places, 0..) |*place, slot| if (place.isThere()) {
            const at = pool.at(slot);
            const box = things.boundsOf(Thing, at) orelse continue;
            try list.append(memory, at);
            try members.append(memory, .of(@floatCast(box.center), @floatCast(box.size), box.facing));
        };
    }
    return .{ .world = world, .list = list.items, .crowd = try .init(memory, members.items, slack) };
}

fn noMemory() noreturn {
    @panic("there is no memory left");
}
