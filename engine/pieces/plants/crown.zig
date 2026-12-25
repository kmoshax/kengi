//! How light comes into a crown, and the body within it: the form inside which hardly any light arrives. Both are found from where the
//! leaves of a plant are, counted in cubes.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const sphere = @import("sphere.zig");
const packing = @import("packing.zig");
const V3 = math.V3;
const splat = math.splat;

const across = 20;

/// A leaf hides half of its area on the average, and less because leaves of one twig hide each other.
pub const leaves_hide = 0.33;

/// Something for each cube.
fn Cubes(comptime Item: type) type {
    return [across][across][across]Item;
}

/// Where neighbours stand, which take the light from the sides.
pub const Stand = enum {
    /// Nobody is near.
    alone,
    /// Open to one side, which is +x.
    edge,
    inside,

    /// How high the lowest living branches are toward `way`, when they are at `usual` for one that stands alone. 0 is the ground and 1 the top.
    pub fn lowest(self: Stand, usual: f32, way: V3) f32 {
        const in_shade = @max(usual, 0.5);
        return switch (self) {
            .alone => usual,
            // What has leaves only on top does not get any lower ones for more light.
            .edge => in_shade + (usual * (0.4 + 0.6 * smooth((usual - 0.5) / 0.4)) - in_shade) * openTo(way),
            .inside => in_shade,
        };
    }

    /// How much light comes past the neighbours.
    fn light(self: Stand, high: f32, way: V3) f32 {
        const over_others = smooth((high - 0.4) / 0.4);
        return switch (self) {
            .alone => 1,
            .edge => @max(over_others, openTo(way)),
            .inside => over_others,
        };
    }

    fn openTo(way: V3) f32 {
        return std.math.clamp(way[0] * 1.6 + 0.35, 0, 1);
    }
};

/// How much light comes from each of the six sides, from 0 to 1: from +x, -x, +y, -y, +z and -z.
const Light = [6]f32;

pub const Crown = struct {
    low: V3,
    size: f32,
    /// How much of the light a cube full of leaves takes away, as a power of e.
    dense: *Cubes(f32),
    light: *Cubes(Light),

    /// `area` is that of the leaves at each place.
    pub fn init(gpa: std.mem.Allocator, places: []const V3, area: f32, stand: Stand) !Crown {
        var low = splat(std.math.inf(f32));
        var high = splat(-std.math.inf(f32));
        for (places) |place| {
            low = @min(low, place);
            high = @max(high, place);
        }
        const size = @max(@reduce(.Max, high - low), 0.01) / (across - 1);
        const self: Crown = .{ .low = low, .size = size, .dense = try gpa.create(Cubes(f32)), .light = try gpa.create(Cubes(Light)) };

        const hides = area * leaves_hide / (size * size);
        self.dense.* = @splat(@splat(@splat(0)));
        for (places) |place| {
            const cube = self.cubeOf(place);
            self.dense[cube[0]][cube[1]][cube[2]] += hides;
        }
        for (0..across) |x| for (0..across) |y| for (0..across) |z| {
            for (&self.light[x][y][z], 0..) |*light, side| {
                var way: [3]i32 = @splat(0);
                way[side / 2] = if (side % 2 == 0) 1 else -1;
                const height = low[1] + size * @as(f32, @floatFromInt(y));
                const from_there: V3 = .{ @floatFromInt(way[0]), 0, @floatFromInt(way[2]) };
                light.* = self.lightFrom(.{ @intCast(x), @intCast(y), @intCast(z) }, way) * if (way[1] == 0) stand.light(height / high[1], from_there) else 1;
            }
        };
        return self;
    }

    pub fn free(self: Crown, gpa: std.mem.Allocator) void {
        gpa.destroy(self.dense);
        gpa.destroy(self.light);
    }

    fn cubeOf(self: Crown, place: V3) @Vector(3, usize) {
        const inside = std.math.clamp((place - self.low) / splat(self.size) + splat(0.5), splat(0), splat(across - 1));
        return @intFromFloat(inside);
    }

    /// The way itself, and four that lean away from it.
    fn lightFrom(self: Crown, cube: [3]i32, way: [3]i32) f32 {
        var sum = 0.36 * self.lightAlong(cube, way);
        const main: usize = if (way[0] != 0) 0 else if (way[1] != 0) 1 else 2;
        for ([_]usize{ (main + 1) % 3, (main + 2) % 3 }) |axis| for ([_]i32{ -1, 1 }) |aside| {
            var leaning = way;
            leaning[axis] = aside;
            sum += 0.16 * self.lightAlong(cube, leaning);
        };
        return sum;
    }

    fn lightAlong(self: Crown, from: [3]i32, step: [3]i32) f32 {
        const long = @sqrt(@as(f32, @floatFromInt(step[0] * step[0] + step[1] * step[1] + step[2] * step[2])));
        var cube = from;
        var passed = 0.5 * self.denseAt(cube);
        while (true) {
            for (&cube, step) |*place, by| place.* += by;
            if (@min(cube[0], cube[1], cube[2]) < 0 or @max(cube[0], cube[1], cube[2]) >= across) return @exp(-passed * long);
            passed += self.denseAt(cube);
        }
    }

    fn denseAt(self: Crown, cube: [3]i32) f32 {
        return self.dense[@intCast(cube[0])][@intCast(cube[1])][@intCast(cube[2])];
    }

    /// How much of the light from the whole sky comes there. trees.slang does the same.
    pub fn skyAt(self: Crown, place: V3) f32 {
        const cube = self.cubeOf(place);
        const light = self.light[cube[0]][cube[1]][cube[2]];
        return 0.45 * light[2] + 0.55 * (light[0] + light[1] + light[4] + light[5]) / 4;
    }

    pub fn lightAt(self: Crown, place: V3) u32 {
        const cube = self.cubeOf(place);
        return packing.light(self.light[cube[0]][cube[1]][cube[2]]);
    }

    /// From outside toward the middle, until so much is in the way. Null when it never is.
    fn passedAt(self: Crown, middle: V3, outward: V3, much: f32) ?f32 {
        const step = 0.02;
        const long = math.length(outward) * step / self.size;
        var passed: f32 = 0;
        var far: f32 = 1.25;
        while (far > 0) : (far -= step) {
            const place = middle + outward * splat(far);
            if (@reduce(.Or, place < self.low - splat(self.size))) continue;
            if (@reduce(.Or, place > self.low + splat(self.size * across))) continue;
            const cube = self.cubeOf(place);
            passed += self.dense[cube[0]][cube[1]][cube[2]] * long;
            if (passed > much) return far;
        }
        return null;
    }

    /// `half` is how far the crown reaches from its middle along each axis.
    pub fn body(self: Crown, middle: V3, half: V3) [layout.body_corners]layout.BodyCorner {
        // Through so much, as a power of e, come seven tenths and a twentieth of the light.
        const begins = 0.35;
        const closes = 3;

        var rim: [layout.body_corners]f32 = undefined;
        var deep: [layout.body_corners]f32 = undefined;
        for (sphere.directions, &rim, &deep) |way, *outer, *inner| {
            outer.* = self.passedAt(middle, way * half, begins) orelse 0;
            inner.* = self.passedAt(middle, way * half, closes) orelse 0;
        }

        var normals: [layout.body_corners]V3 = @splat(splat(0));
        for (sphere.triangles(sphere.levels - 1)) |corners| {
            var places: [3]V3 = undefined;
            for (&places, corners) |*place, corner| place.* = sphere.directions[corner] * half * splat(rim[corner]);
            const normal = math.cross(places[1] - places[0], places[2] - places[0]);
            for (corners) |corner| normals[corner] += normal;
        }

        var all: [layout.body_corners]layout.BodyCorner = undefined;
        for (&all, sphere.directions, rim, deep, normals) |*corner, way, outer, inner, normal| corner.* = .{
            .rim = middle + way * half * splat(outer),
            .deep = middle + way * half * splat(inner),
            // Smoother than it is, because leaves turn to every side.
            .normal = packing.direction(math.normalize(math.normalize(normal + way * splat(1e-6)) + way)),
            .rim_light = self.lightAt(middle + way * half * splat(outer)),
            .deep_light = self.lightAt(middle + way * half * splat(inner)),
        };
        return all;
    }
};

fn smooth(share: f32) f32 {
    const inside = std.math.clamp(share, 0, 1);
    return inside * inside * (3 - 2 * inside);
}
