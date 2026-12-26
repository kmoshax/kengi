//! Finds what a ray hits among many triangles.
const std = @import("std");
const hot = @import("hot");
const vectors = @import("vectors.zig");
const Allocator = std.mem.Allocator;
const Point = vectors.Point;
const V3 = vectors.V3;

/// Triangles in boxes inside of boxes.
pub const Rays = struct {
    points: []const Point,
    corners: []const [3]u32,
    boxes: []const Box,
    /// The triangles, so that those of a box follow each other.
    order: []const u32,

    pub const Hit = struct {
        far: f64,
        triangle: u32,
        /// How much its second and third corner count there.
        second: f64,
        third: f64,
    };

    const Box = struct { low: Point, high: Point, inside: Inside };
    const Inside = union(enum) { boxes: [2]u32, triangles: struct { first: u32, count: u32 } };

    /// What all boxes are asked about one ray.
    const Ray = struct {
        from: V3,
        /// How far it goes for each metre to the side, up and ahead.
        steps: V3,
        /// Which of these ways it never goes.
        stays: @Vector(3, bool),

        const forever = vectors.all(std.math.inf(f64));

        fn init(from: V3, along: V3) Ray {
            return .{ .from = from, .steps = vectors.all(1) / along, .stays = along == vectors.all(0) };
        }

        /// A side of a box belongs to it, also for a ray that lies in that side.
        fn crosses(self: Ray, box: *const Box, reach: f64) bool {
            const low = vectors.from(box.low);
            const high = vectors.from(box.high);
            const one = (low - self.from) * self.steps;
            const other = (high - self.from) * self.steps;
            const is_beside = @select(bool, self.from < low, self.from < low, self.from > high);

            const begins = @select(f64, self.stays, @select(f64, is_beside, forever, -forever), @min(one, other));
            const ends = @select(f64, self.stays, forever, @max(one, other));
            return @max(@reduce(.Max, begins), 0) <= @min(@reduce(.Min, ends), reach);
        }
    };

    const leaf = 4;
    /// Each box has half of the triangles of the one around it.
    const deepest = 64;

    /// The lists that are given have to stay.
    pub const init = hot.function("tailor.Rays.init", initNow);

    fn initNow(gpa: Allocator, points: []const Point, corners: []const [3]u32) Allocator.Error!Rays {
        const middles = try gpa.alloc(Point, corners.len);
        defer gpa.free(middles);
        for (corners, middles) |triangle, *middle| {
            const sum = vectors.from(points[triangle[0]]) + vectors.from(points[triangle[1]]) + vectors.from(points[triangle[2]]);
            middle.* = vectors.kept(sum / vectors.all(3));
        }

        const order = try gpa.alloc(u32, corners.len);
        for (order, 0..) |*number, i| number.* = @intCast(i);
        var building: Building = .{ .gpa = gpa, .points = points, .corners = corners, .middles = middles, .order = order };
        _ = try building.box(0, order.len);
        return .{ .points = points, .corners = corners, .boxes = try building.boxes.toOwnedSlice(gpa), .order = order };
    }

    const Building = struct {
        gpa: Allocator,
        points: []const Point,
        corners: []const [3]u32,
        middles: []const Point,
        order: []u32,
        boxes: std.ArrayList(Box) = .empty,

        fn box(self: *Building, first: usize, count: usize) Allocator.Error!u32 {
            const number: u32 = @intCast(self.boxes.items.len);
            const new = try self.boxes.addOne(self.gpa);
            const low, const high = self.around(self.order[first..][0..count]);
            new.* = .{ .low = low, .high = high, .inside = .{ .triangles = .{ .first = @intCast(first), .count = @intCast(count) } } };
            if (count <= leaf) return number;

            const size = high - low;
            const longest = std.simd.firstIndexOfValue(size, @reduce(.Max, size)).?;
            std.mem.sort(u32, self.order[first..][0..count], Along{ .middles = self.middles, .axis = longest }, Along.comesFirst);

            const half = count / 2;
            const parts = [2]u32{ try self.box(first, half), try self.box(first + half, count - half) };
            self.boxes.items[number].inside = .{ .boxes = parts };
            return number;
        }

        fn around(self: *const Building, triangles: []const u32) [2]@Vector(3, f32) {
            var low: @Vector(3, f32) = @splat(std.math.inf(f32));
            var high = -low;
            for (triangles) |triangle| for (self.corners[triangle]) |corner| {
                const at: @Vector(3, f32) = self.points[corner];
                low = @min(low, at);
                high = @max(high, at);
            };
            return .{ low, high };
        }
    };

    const Along = struct {
        middles: []const Point,
        axis: usize,

        fn comesFirst(self: Along, a: u32, b: u32) bool {
            return self.middles[a][self.axis] < self.middles[b][self.axis];
        }
    };

    /// The nearest triangle in this direction.
    pub fn hit(self: *const Rays, from: V3, along: V3, reach: f64) ?Hit {
        return self.find(.nearest, from, along, reach);
    }

    pub fn isFree(self: *const Rays, from: V3, along: V3, reach: f64) bool {
        return self.find(.any, from, along, reach) == null;
    }

    /// Which way the outside of a triangle looks. It is as long as twice its size.
    pub fn facing(self: *const Rays, triangle: u32) V3 {
        const a, const b, const c = self.places(triangle);
        return vectors.cross(b - a, c - a);
    }

    fn places(self: *const Rays, triangle: u32) [3]V3 {
        const a, const b, const c = self.corners[triangle];
        return .{ vectors.from(self.points[a]), vectors.from(self.points[b]), vectors.from(self.points[c]) };
    }

    fn find(self: *const Rays, comptime wanted: enum { nearest, any }, from: V3, along: V3, reach: f64) ?Hit {
        if (self.corners.len == 0) return null;
        const ray: Ray = .init(from, along);
        var best: ?Hit = null;
        var far = reach;

        var waiting: [deepest]u32 = undefined;
        waiting[0] = 0;
        var count: usize = 1;
        while (count > 0) {
            count -= 1;
            const box = &self.boxes[waiting[count]];
            if (!ray.crosses(box, far)) continue;

            switch (box.inside) {
                .boxes => |parts| {
                    waiting[count..][0..2].* = parts;
                    count += 2;
                },
                .triangles => |some| for (self.order[some.first..][0..some.count]) |triangle| {
                    const found = self.hitTriangle(triangle, from, along, far) orelse continue;
                    if (wanted == .any) return found;
                    best = found;
                    far = found.far;
                },
            }
        }
        return best;
    }

    /// As Moeller and Trumbore do it.
    fn hitTriangle(self: *const Rays, triangle: u32, from: V3, along: V3, reach: f64) ?Hit {
        const a, const b, const c = self.places(triangle);
        const u = b - a;
        const v = c - a;
        const p = vectors.cross(along, v);
        const size = vectors.dot(u, p);
        if (@abs(size) < 1e-14) return null;

        const away = from - a;
        const second = vectors.dot(away, p) / size;
        if (second < 0 or second > 1) return null;
        const q = vectors.cross(away, u);
        const third = vectors.dot(along, q) / size;
        if (third < 0 or second + third > 1) return null;
        const far = vectors.dot(v, q) / size;
        return if (far > 0 and far < reach) .{ .far = far, .triangle = triangle, .second = second, .third = third } else null;
    }
};

const golden: f64 = @as(f64, std.math.pi) * (3 - @sqrt(@as(f64, 5)));

/// Directions that are spread evenly over a half ball around +z, more of them where light counts more.
pub fn halfBall(comptime count: usize) [count]V3 {
    var all: [count]V3 = undefined;
    for (&all, 0..) |*way, i| {
        const number = vectors.float(i);
        const radius = @sqrt((number + 0.5) / vectors.float(count));
        way.* = .{ @cos(number * golden) * radius, @sin(number * golden) * radius, @sqrt(1 - radius * radius) };
    }
    return all;
}

/// Directions that are spread evenly over a whole ball.
pub fn ball(comptime count: usize) [count]V3 {
    var all: [count]V3 = undefined;
    for (&all, 0..) |*way, i| {
        const number = vectors.float(i);
        const height = 1 - (2 * number + 1) / vectors.float(count);
        const radius = @sqrt(1 - height * height);
        way.* = .{ @cos(number * golden) * radius, height, @sin(number * golden) * radius };
    }
    return all;
}
