const std = @import("std");
const math = @import("math");
const Near = @import("near.zig").Near;
const Shape = @import("physics.zig").Shape;
const Stuff = @import("physics.zig").Stuff;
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

/// Distance along a ray to a shape, or null when it misses or enters it further away than `reach`.
pub fn rayShape(from: V3, direction: V3, shape: Shape, reach: f32) ?f32 {
    const low: V3 = shape.low;
    const high: V3 = shape.high;
    const around = rayBox(from, direction, (low + high) * splat(0.5), high - low) orelse return null;
    if (around >= reach) return null;

    var inside: Inside = .{};
    for (shape.planes) |plane| {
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

/// Distance to the first thing in the world, or `reach` when nothing is in the way.
pub fn ray(world: anytype, from: V3, direction: V3, reach: f32) f32 {
    var nearest = reach;
    inline for (comptime std.meta.fieldNames(@TypeOf(world))) |part| {
        if (@field(world, part).distance(from, direction, nearest)) |far| nearest = @min(nearest, far);
    }
    return nearest;
}

/// What a ray ran into. `out` is the way out of the side that it hit.
pub const Hit = struct { distance: f32, out: V3, stuff: Stuff };

/// The same as `ray`, with what was hit there. It only reads, but takes a little longer.
pub fn hit(world: anytype, from: V3, direction: V3, reach: f32) ?Hit {
    const distance = ray(world, from, direction, reach);
    if (distance >= reach) return null;

    const place = from + direction * splat(distance);
    var near: Near = .{};
    near.find(world, place - splat(Near.touching), place + splat(Near.touching));
    const side = near.sideAt(place, direction) orelse return .{ .distance = distance, .out = -direction, .stuff = .unknown };
    return .{ .distance = distance, .out = side.out, .stuff = side.stuff };
}
