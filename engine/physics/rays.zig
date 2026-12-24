const std = @import("std");
const math = @import("math");
const pack = @import("scene");
const physics = @import("physics.zig");
const V3 = math.V3;
const splat = math.splat;

/// Where a ray goes into something and where it leaves it. Every side makes that part shorter.
const Inside = struct {
    enters: f32 = 0,
    leaves: f32 = std.math.inf(f32),

    fn first(self: Inside) ?f32 {
        return if (self.enters <= self.leaves) self.enters else null;
    }
};

/// Distance along a ray to an upright box, or null when it misses. `direction` must have length 1.
pub fn rayBox(from: V3, direction: V3, center: V3, size: V3) ?f32 {
    const half = size * splat(0.5);
    var inside: Inside = .{};

    inline for (0..3) |axis| {
        const offset = from[axis] - center[axis];
        const along_the_side = @abs(direction[axis]) < 1e-8;
        if (along_the_side) {
            if (@abs(offset) > half[axis]) return null;
        } else {
            const low = (-half[axis] - offset) / direction[axis];
            const high = (half[axis] - offset) / direction[axis];
            inside.enters = @max(inside.enters, @min(low, high));
            inside.leaves = @min(inside.leaves, @max(low, high));
        }
    }
    return inside.first();
}

fn raySolid(from: V3, direction: V3, solid: pack.Solid) ?f32 {
    var inside: Inside = .{};

    for (physics.planesOf(solid)) |plane| {
        const outside = math.dot(@as(V3, plane.normal), from) - plane.far;
        const speed = math.dot(@as(V3, plane.normal), direction);
        const along_the_side = @abs(speed) < 1e-8;
        if (along_the_side) {
            if (outside > 0) return null;
        } else if (speed < 0) {
            inside.enters = @max(inside.enters, -outside / speed);
        } else {
            inside.leaves = @min(inside.leaves, -outside / speed);
        }
    }
    return inside.first();
}

/// Distance to the first wall, or `reach` when nothing is in the way.
pub fn rayLevel(level: []const physics.Block, from: V3, direction: V3, reach: f32) f32 {
    var nearest = reach;

    if (physics.cells.size[0] > 0) {
        if (physics.cells.ray(from, direction, reach)) |hit| nearest = @min(nearest, hit.far);
    }

    if (physics.map.solids.len == 0) {
        for (level) |box| nearest = @min(nearest, rayBox(from, direction, box.center, box.size) orelse continue);
    }

    for (physics.map.solids) |solid| {
        if (solid.planes.lets_rays_through) continue;
        const low: V3 = solid.low;
        const high: V3 = solid.high;
        const around = rayBox(from, direction, (low + high) * splat(0.5), high - low) orelse continue;
        if (around < nearest) nearest = @min(nearest, raySolid(from, direction, solid) orelse continue);
    }
    return nearest;
}
