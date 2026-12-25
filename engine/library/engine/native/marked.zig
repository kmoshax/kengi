//! Places that the map marks with a name, for the game to find.
const std = @import("std");
const Marked = @import("scene").Place;
const work = @import("work.zig");

pub fn countOnMap(name: anytype) i64 {
    var places: Places = .{ .name = name.slice() };
    var count: i64 = 0;
    while (places.next()) |_| count += 1;
    return count;
}

pub fn markedOnMap(name: anytype, number: i64) ?struct { @Vector(3, f64), f64, f64 } {
    const count = countOnMap(name);
    if (count == 0) return null;

    var places: Places = .{ .name = name.slice() };
    for (0..@intCast(@mod(number, count))) |_| _ = places.next();
    const place = places.next().?;
    return .{ @as(@Vector(3, f32), place.position), place.yaw, place.pitch };
}

/// Goes through all with this name.
const Places = struct {
    name: []const u8,
    at: usize = 0,

    fn next(self: *Places) ?Marked {
        const places = work.shared.places[0..work.shared.place_count];
        while (self.at < places.len) {
            const place = places[self.at];
            self.at += 1;
            if (std.mem.eql(u8, std.mem.sliceTo(&place.name, 0), self.name)) return place;
        }
        return null;
    }
};
