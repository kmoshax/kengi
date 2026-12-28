//! What the map gives a name, for the game to find.
const std = @import("std");
const core = @import("core");
const scene = @import("scene");
const work = @import("work.zig");

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

pub fn countOnMap(name: anytype) i64 {
    return countOf(allPlaces(), name);
}

/// After the last one comes the first again.
pub fn markedOnMap(name: anytype, number: i64) ?struct { Place, f64, f64 } {
    const count = countOf(allPlaces(), name);
    if (count == 0) return null;

    const place = &allPlaces()[find(allPlaces(), name, @intCast(@mod(number, count))).?];
    return .{ wide(place.position), place.yaw, place.pitch };
}

pub fn placesNear(name: anytype, at: Place, reach: f64) core.List(i64) {
    const middle: @Vector(3, f32) = @floatCast(at);
    const most: f32 = @floatCast(reach * reach);
    var found: core.List(i64) = .{};
    var number: i64 = 0;
    for (allPlaces()) |*place| {
        if (!isNamed(place, name)) continue;
        const way = @as(@Vector(3, f32), place.position) - middle;
        if (@reduce(.Add, way * way) < most) found.append(number);
        number += 1;
    }
    return found;
}

/// Its middle, its yaw, its size, its hinge, and the number of its shape. That is below 0, so it is the same on a server, which has no files
/// of shapes.
pub fn looseNamed(name: anytype, number: i64) ?struct { Place, f64, Place, Place, i64 } {
    const index = find(allLoose(), name, std.math.cast(usize, number) orelse return null) orelse return null;
    const loose = &allLoose()[index];
    return .{ wide(loose.position), loose.yaw, wide(loose.size), wide(loose.hinge), -1 - @as(i64, @intCast(index)) };
}

/// The middle, the size and the yaw of the one that holds a place.
pub fn regionAround(name: anytype, place: Place) ?struct { Place, Place, f64 } {
    for (work.shared.pieces.map.regions.all()) |*region| {
        if (isNamed(region, name) and region.holds(@floatCast(place))) return .{ wide(region.middle), wide(region.size), region.yaw };
    }
    return null;
}

fn allPlaces() []const scene.Place {
    return work.shared.pieces.map.places.all();
}

fn allLoose() []const scene.Loose {
    return work.shared.pieces.map.loose.all();
}

fn countOf(all: anytype, name: anytype) i64 {
    var count: i64 = 0;
    for (all) |*one| count += @intFromBool(isNamed(one, name));
    return count;
}

/// Where that one with this name is among all.
fn find(all: anytype, name: anytype, number: usize) ?usize {
    var left = number;
    for (all, 0..) |*one, index| {
        if (!isNamed(one, name)) continue;
        if (left == 0) return index;
        left -= 1;
    }
    return null;
}

fn isNamed(one: anytype, name: anytype) bool {
    return std.mem.eql(u8, std.mem.sliceTo(&one.name, 0), name.slice());
}

fn wide(place: [3]f32) Place {
    return @as(@Vector(3, f32), place);
}
