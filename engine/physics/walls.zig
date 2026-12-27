//! The part of the world that is near one body, as hulls.
const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");
const Form = @import("form.zig").Form;
const Hull = @import("hull.zig").Hull;
const Matrix = @import("matrix.zig").Matrix;
const Mover = @import("mover.zig").Mover;
const Near = physics.Near;
const V3 = math.V3;
const splat = math.splat;

/// How far from a face, and from its rim, something else is looked for.
const in_front = 0.01;

pub const Bounds = struct {
    low: V3,
    high: V3,

    pub fn overlap(self: Bounds, other: Bounds) bool {
        return @reduce(.And, self.low <= other.high) and @reduce(.And, other.low <= self.high);
    }

    fn holds(self: Bounds, point: V3) bool {
        return @reduce(.And, self.low < point) and @reduce(.And, point < self.high);
    }
};

pub const Walls = struct {
    near: Near,
    hulls: [most]Hull,
    bounds: [most]Bounds,
    count: usize,

    const most = 256;

    pub fn find(self: *Walls, world: anytype, bounds: Bounds) void {
        self.near.find(world, bounds.low, bounds.high);
        self.take(&self.near, bounds);
    }

    /// The same for what somebody else has found, if it lies between these.
    pub fn take(self: *Walls, near: *const Near, bounds: Bounds) void {
        self.count = 0;

        for (near.boxes[0..near.box_count]) |box| {
            const half = @as(V3, box.size) * splat(0.5);
            const hull = self.add(bounds, .{ .low = box.center - half, .high = box.center + half }) orelse continue;
            hull.setBox(box.center, .fromRotation(math.rotation.none), half);
        }
        for (near.shapes[0..near.shape_count]) |shape| {
            const hull = self.add(bounds, .{ .low = shape.low, .high = shape.high }) orelse continue;
            hull.setShape(shape);
        }
    }

    pub fn all(self: *const Walls) []const Hull {
        return self.hulls[0..self.count];
    }

    fn add(self: *Walls, wanted: Bounds, bounds: Bounds) ?*Hull {
        if (self.count == most or !wanted.overlap(bounds)) return null;
        self.bounds[self.count] = bounds;
        self.count += 1;
        return &self.hulls[self.count - 1];
    }

    /// Where two solids stand side by side, nothing may catch on the side of the second while it slides over the first. So a face
    /// is hidden when something else stands in front of it, there where the body would touch it.
    pub fn hideFaces(self: *Walls, form: Form, mover: *const Mover) void {
        if (self.count < 2) return;
        for (self.hulls[0..self.count], 0..) |*hull, own| {
            for (hull.faces[0..hull.face_count]) |*face| {
                const touching = mover.position + outermost(form, mover.turned, -face.normal) * splat(0.9);
                const on_face = hull.nearestOnFace(face.*, touching);
                const inward = math.approach(on_face, hull.middleOf(face.*), in_front);
                face.hidden = self.isInsideOther(own, inward + face.normal * splat(in_front));
            }
        }
    }

    fn isInsideOther(self: *const Walls, own: usize, point: V3) bool {
        for (self.all(), self.bounds[0..self.count], 0..) |*hull, bounds, other| {
            if (other != own and bounds.holds(point) and hull.holds(point)) return true;
        }
        return false;
    }

    /// How far along a way from `from` to `to` something solid begins, or null when the way is free. What holds `from` does not count.
    pub fn firstOnWay(self: *const Walls, from: V3, to: V3) ?f32 {
        const far = math.length(to - from);
        const direction = math.normalize(to - from);

        var nearest = far;
        for (self.near.boxes[0..self.near.box_count]) |box| {
            const wall = physics.rayBox(from, direction, box.center, box.size) orelse continue;
            if (wall > 0) nearest = @min(nearest, wall);
        }
        for (self.near.shapes[0..self.near.shape_count]) |shape| {
            const wall = physics.rayShape(from, direction, shape, nearest) orelse continue;
            if (wall > 0) nearest = @min(nearest, wall);
        }
        return if (nearest < far) nearest else null;
    }
};

/// From the middle to the corner, side or end that is furthest out in a direction.
fn outermost(form: Form, turned: Matrix, direction: V3) V3 {
    var way: V3 = @splat(0);
    for ([3]V3{ turned.x, turned.y, turned.z }, form.half) |axis, half| {
        const lean = math.dot(axis, direction);
        const lies_flat = @abs(lean) < 0.005;
        if (!lies_flat) way += axis * splat(std.math.sign(lean) * half);
    }
    return way;
}
