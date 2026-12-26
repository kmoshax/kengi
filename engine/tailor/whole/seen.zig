//! What of a skin can be seen past the clothes.
const std = @import("std");
const hot = @import("hot");
const normals = @import("normals.zig");
const rays = @import("../rays.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Point = vectors.Point;
const Polygons = @import("../scans/obj.zig").Polygons;
const Rays = rays.Rays;
const V3 = vectors.V3;
const all = vectors.all;

/// Whoever looks from further away than this, in metres, looks from outside.
const outside = 0.6;
const directions = 96;
/// In so many directions one looks out of a point that is seen. A single one may only go through the seam between two pieces.
const enough = 3;

pub const Sight = struct {
    clothes: *const Rays,
    ways: [directions]V3,

    pub fn init(clothes: *const Rays) Sight {
        return .{ .clothes = clothes, .ways = rays.ball(directions) };
    }

    /// Whether anybody can see this point past the clothes.
    pub fn isSeen(self: *const Sight, at: V3) bool {
        var free: usize = 0;
        for (self.ways) |way| {
            if (self.clothes.isFree(at, way, outside)) free += 1;
            if (free == enough) return true;
        }
        return false;
    }
};

/// Leaves out the skin that nobody can see, so that it never comes through what covers it.
pub const uncovered = hot.function("tailor.seen.uncovered", uncoveredNow);

fn uncoveredNow(gpa: Allocator, points: []const Point, skin: *const Polygons, clothes: *const Rays, helpers: together.Together) Allocator.Error!Polygons {
    const directions_out = try gpa.alloc(Point, points.len);
    normals.find(directions_out, points, &.{skin.*});

    const is_open = try gpa.alloc(bool, points.len);
    @memset(is_open, false);
    for (skin.corners) |corner| is_open[corner.point] = true;
    const looking: Looking = .{ .points = points, .normals = directions_out, .sight = .init(clothes), .is_open = is_open };
    together.each(helpers, points.len, &looking, Looking.look);

    // Into an opening one can look a little way, the more so when a hand bends.
    const beyond = 5;
    const is_beside = try gpa.alloc(bool, skin.ends.len);
    for (0..beyond) |_| {
        for (is_beside, 0..) |*beside, number| beside.* = isAnyOpen(skin.of(number), is_open);
        for (is_beside, 0..) |beside, number| if (beside) for (skin.of(number)) |corner| {
            is_open[corner.point] = true;
        };
    }

    var left: Polygons.Making = .{};
    for (0..skin.ends.len) |number| if (isAnyOpen(skin.of(number), is_open)) try left.add(gpa, skin.of(number));
    return left.done();
}

fn isAnyOpen(polygon: anytype, is_open: []const bool) bool {
    for (polygon) |corner| if (is_open[corner.point]) return true;
    return false;
}

const Looking = struct {
    points: []const Point,
    normals: []const Point,
    sight: Sight,
    is_open: []bool,

    /// Clothes lie no farther from the skin than this.
    const thickest = 0.09;
    /// Toes may stick out of a shoe a little, and are covered all the same.
    const sticks_out = 0.012;

    fn look(self: *const Looking, point: usize) void {
        if (!self.is_open[point]) return;
        const at = vectors.from(self.points[point]);
        const way = vectors.from(self.normals[point]);
        self.is_open[point] = !self.isBelow(at, way) and !self.isBehind(at, way) and self.sight.isSeen(at);
    }

    /// Out from the skin one sees the inside of what covers it.
    fn isBelow(self: *const Looking, at: V3, way: V3) bool {
        const clothes = self.sight.clothes;
        for ([_]f64{ -sticks_out, 0 }) |out| {
            const hit = clothes.hit(at + way * all(out), way, thickest) orelse continue;
            if (vectors.dot(clothes.facing(hit.triangle), way) > 0) return true;
        }
        return false;
    }

    /// Out from the skin another layer may be nearer than the inside of this one, and back to it another sleeve, as in the bend of an
    /// elbow. So one also looks back from outside.
    fn isBehind(self: *const Looking, at: V3, way: V3) bool {
        const clothes = self.sight.clothes;
        for ([_]f64{ 0.01, 0.03, thickest }) |out| {
            const hit = clothes.hit(at + way * all(out), -way, out + sticks_out) orelse continue;
            if (vectors.dot(clothes.facing(hit.triangle), way) > 0) return true;
        }
        return false;
    }
};
