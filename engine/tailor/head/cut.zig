//! Cuts a mesh in two and keeps one side of it (after Sutherland and Hodgman, 1974).
const std = @import("std");
const bones = @import("../bones.zig");
const obj = @import("../scans/obj.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Corner = obj.Corner;
const Holds = bones.Holds;
const Place = vectors.Place;
const Point = vectors.Point;
const Polygons = obj.Polygons;

/// Part of a mesh, with new points where its edges cross the cut.
pub const Cut = struct {
    points: []const Point,
    places: []const Place,
    /// What is left of each polygon, under the same number. Nothing is left of some.
    polygons: Polygons,
    /// The new points, one after another around the longest hole.
    edge: []const Corner,
    /// So many points were there before.
    known: usize,
    /// Where each new point is.
    crossings: []const Between,

    /// Something that each point of the whole mesh has, for the points of this part.
    pub fn moves(self: *const Cut, gpa: Allocator, of_whole: []const Point) ![]Point {
        return followed(3, gpa, of_whole, self.crossings);
    }

    pub fn holds(self: *const Cut, gpa: Allocator, of_whole: []const Holds) ![]Holds {
        const all = try gpa.alloc(Holds, self.points.len);
        @memcpy(all[0..of_whole.len], of_whole);
        for (all[of_whole.len..], self.crossings) |*new, between| {
            new.* = bones.mixed(&.{ &of_whole[between.first], &of_whole[between.second] }, &.{ 1 - between.share, between.share });
        }
        return all;
    }
};

/// A point that is so far on the way from one to another.
const Between = struct { first: u32, second: u32, share: f64 };

/// The same list, and after it what the new points have.
fn followed(comptime width: usize, gpa: Allocator, list: []const [width]f32, crossings: []const Between) ![][width]f32 {
    const all = try gpa.alloc([width]f32, list.len + crossings.len);
    @memcpy(all[0..list.len], list);
    for (all[list.len..], crossings) |*new, between| {
        for (new, list[between.first], list[between.second]) |*value, first, second| {
            value.* = @floatCast(first * (1 - between.share) + second * between.share);
        }
    }
    return all;
}

/// The same edge of two polygons is crossed in one place.
const Crossings = struct {
    made: std.AutoArrayHashMapUnmanaged([2]u32, Between) = .empty,

    fn at(self: *Crossings, gpa: Allocator, between: Between) !u32 {
        const edge = [2]u32{ @min(between.first, between.second), @max(between.first, between.second) };
        const entry = try self.made.getOrPutValue(gpa, edge, between);
        return @intCast(entry.index);
    }
};

/// Keeps what has a height above zero. `side` has a function `height(point: Point, polygon: usize) f64`.
pub fn above(gpa: Allocator, points: []const Point, places: []const Place, polygons: Polygons, side: anytype) !Cut {
    var left: Polygons.Making = .{};
    var new_points: Crossings = .{};
    var new_places: Crossings = .{};
    var ways: Ways = .{ .gpa = gpa };
    var heights: std.ArrayList(f64) = .empty;

    for (0..polygons.ends.len) |number| {
        const polygon = polygons.of(number);
        heights.clearRetainingCapacity();
        for (polygon) |corner| try heights.append(gpa, side.height(points[corner.point], number));

        var crossed: [2]Corner = undefined;
        var count: usize = 0;
        for (polygon, heights.items, 0..) |corner, height, i| {
            const next = (i + 1) % polygon.len;
            const is_kept = height >= 0;
            if (is_kept) try left.corners.append(gpa, corner);
            if (is_kept == (heights.items[next] >= 0)) continue;

            const other = polygon[next];
            const share = height / (height - heights.items[next]);
            const crossing: Corner = .{
                .point = try new_points.at(gpa, .{ .first = corner.point, .second = other.point, .share = share }) + @as(u32, @intCast(points.len)),
                .place = try new_places.at(gpa, .{ .first = corner.place, .second = other.place, .share = share }) + @as(u32, @intCast(places.len)),
            };
            try left.corners.append(gpa, crossing);
            if (count < 2) crossed[count] = crossing;
            count += 1;
        }
        try left.end(gpa);
        if (count == 2) try ways.add(crossed);
    }

    return .{
        .points = try followed(3, gpa, points, new_points.made.values()),
        .places = try followed(2, gpa, places, new_places.made.values()),
        .polygons = left.done(),
        .edge = try ways.longest(),
        .known = points.len,
        .crossings = new_points.made.values(),
    };
}

/// Which new points are beside each other.
const Ways = struct {
    gpa: Allocator,
    from: std.AutoArrayHashMapUnmanaged(u32, std.ArrayList(Corner)) = .empty,

    fn add(self: *Ways, crossed: [2]Corner) !void {
        for (crossed, [2]Corner{ crossed[1], crossed[0] }) |here, there| {
            const entry = try self.from.getOrPutValue(self.gpa, here.point, .empty);
            try entry.value_ptr.append(self.gpa, there);
        }
    }

    /// Whatever is inside of a throat makes shorter ones.
    fn longest(self: *const Ways) ![]const Corner {
        var left: std.AutoHashMapUnmanaged(u32, void) = .empty;
        for (self.from.keys()) |point| try left.put(self.gpa, point, {});

        var best: []const Corner = &.{};
        for (self.from.keys()) |begin| {
            if (!left.contains(begin)) continue;
            const loop = try self.loopFrom(begin, &left);
            if (loop.len > best.len) best = loop;
        }
        return best;
    }

    fn loopFrom(self: *const Ways, begin: u32, left: *std.AutoHashMapUnmanaged(u32, void)) ![]const Corner {
        var loop: std.ArrayList(Corner) = .empty;
        var here = begin;
        while (true) {
            _ = left.remove(here);
            const beside = self.from.get(here).?.items;
            const ahead = for (beside) |corner| {
                if (left.contains(corner.point)) break corner;
            } else {
                for (beside) |corner| if (corner.point == begin) {
                    try loop.append(self.gpa, corner);
                    break;
                };
                return loop.items;
            };
            try loop.append(self.gpa, ahead);
            here = ahead.point;
        }
    }
};
