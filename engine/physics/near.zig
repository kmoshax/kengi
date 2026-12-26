const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");
const Box = physics.Box;
const Plane = physics.Plane;
const Shape = physics.Shape;
const V3 = math.V3;
const splat = math.splat;

/// What is near a moving box, picked once per move. It must stay where it is, because shapes point into it.
pub const Near = struct {
    boxes: [256]Box = undefined,
    box_count: usize = 0,
    shapes: [most_shapes]Shape = undefined,
    shape_count: usize = 0,
    /// Of shapes that are worked out only now, and stand nowhere else.
    planes: [most_shapes * planes_each]Plane = undefined,

    const most_shapes = 96;
    pub const planes_each = 8;

    /// What is between these corners, for a moment only: until somebody on the same thread asks again.
    pub fn between(world: anytype, low: V3, high: V3) *const Near {
        borrowed.find(world, low, high);
        return &borrowed;
    }

    /// Forgets what it knew and looks around again.
    pub fn find(self: *Near, world: anytype, low: V3, high: V3) void {
        self.box_count = 0;
        self.shape_count = 0;
        inline for (comptime std.meta.fieldNames(@TypeOf(world))) |part| @field(world, part).near(low, high, self);
    }

    pub fn addBox(self: *Near, box: Box) void {
        if (self.box_count == self.boxes.len) return;
        self.boxes[self.box_count] = box;
        self.box_count += 1;
    }

    pub fn addShape(self: *Near, shape: Shape) void {
        if (self.shape_count == self.shapes.len) return;
        self.shapes[self.shape_count] = shape;
        self.shape_count += 1;
    }

    /// The same for one whose planes nobody else keeps. There are up to `planes_each`.
    pub fn addMadeShape(self: *Near, low: V3, high: V3, planes: []const Plane) void {
        if (self.shape_count == self.shapes.len) return;
        const room = self.planes[self.shape_count * planes_each ..][0..planes.len];
        @memcpy(room, planes);
        self.addShape(.{ .low = low, .high = high, .planes = room });
    }

    pub fn touches(self: *const Near, position: V3, size: V3) bool {
        for (self.boxes[0..self.box_count]) |box| if (overlaps(box, position, size)) return true;
        for (self.shapes[0..self.shape_count]) |shape| if (wayOut(shape, position, size, 1, 1) != null) return true;
        return false;
    }

    /// Closer than this to a side is on it.
    pub const touching = 0.01;

    pub const Side = struct { out: V3, stuff: physics.Stuff, gap: f32 };

    /// The side that something came to on its way. What says what it is made of goes before what does not.
    pub fn sideAt(self: *const Near, place: V3, direction: V3) ?Side {
        var best: ?Side = null;
        for (self.shapes[0..self.shape_count]) |shape| {
            best = better(best, sideOf(shape.planes, shape.stuff, place, direction));
        }
        for (self.boxes[0..self.box_count]) |box| {
            best = better(best, sideOf(&planesOf(box), box.stuff, place, direction));
        }
        return best;
    }

    /// Where along `axis` something in the way leaves a box that has just moved there by `step`, or null when the way is free.
    pub fn stop(self: *const Near, moved_to: V3, size: V3, axis: usize, step: f32) ?f32 {
        const back: f32 = if (step > 0) -1 else 1;
        // Never thrown further than this step went: anything more was already stuck before it.
        const furthest = @abs(step) + 0.02;
        var position: [3]f32 = moved_to;
        var stopped = false;

        for (self.shapes[0..self.shape_count]) |shape| {
            const out = wayOut(shape, position, size, axis, back) orelse continue;
            position[axis] += back * @min(out, furthest);
            stopped = true;
        }

        for (self.boxes[0..self.box_count]) |box| {
            if (!overlaps(box, position, size)) continue;
            const reach = (box.size[axis] + @as([3]f32, size)[axis]) * 0.5;
            const out = (box.center[axis] - position[axis]) * back + reach;
            position[axis] += back * @min(out, furthest);
            stopped = true;
        }
        return if (stopped) position[axis] else null;
    }
};

/// Making such a large one anew takes longer than asking it.
threadlocal var borrowed: Near = .{};

fn overlaps(box: Box, position: V3, size: V3) bool {
    const reach = (@as(V3, box.size) + size) * splat(0.5) - splat(1e-4);
    return @reduce(.And, @abs(position - @as(V3, box.center)) < reach);
}

/// How far a box must go along `axis` to leave a shape, or null when they do not touch. `direction` is 1 or -1.
fn wayOut(shape: Shape, position: V3, size: V3, axis: usize, direction: f32) ?f32 {
    const half = size * splat(0.5);
    if (@reduce(.Or, position + half <= @as(V3, shape.low)) or @reduce(.Or, position - half >= @as(V3, shape.high))) return null;

    var nearest = std.math.inf(f32);
    for (shape.planes) |plane| {
        const normal: V3 = plane.normal;
        const inside = plane.far + math.dot(@abs(normal), half) - math.dot(normal, position);
        if (inside <= 1e-4) return null;

        const along = plane.normal[axis] * direction;
        if (along > 1e-3) nearest = @min(nearest, inside / along);
    }
    return nearest;
}

fn better(known: ?Near.Side, other: ?Near.Side) ?Near.Side {
    const first = known orelse return other;
    const second = other orelse return known;
    const first_says = first.stuff != .unknown;
    const second_says = second.stuff != .unknown;
    if (first_says != second_says) return if (first_says) first else second;
    return if (first.gap <= second.gap) first else second;
}

/// The side of a shape that this place lies on, seen from where `direction` comes from.
fn sideOf(planes: []const Plane, stuff: physics.Stuff, place: V3, direction: V3) ?Near.Side {
    var side: ?Near.Side = null;
    for (planes) |plane| {
        const normal: V3 = plane.normal;
        const above = math.dot(normal, place) - plane.far;
        if (above > Near.touching) return null;
        if (@abs(above) > Near.touching or math.dot(normal, direction) >= 0) continue;
        side = better(side, .{ .out = normal, .stuff = stuff, .gap = @abs(above) });
    }
    return side;
}

fn planesOf(box: Box) [6]Plane {
    var planes: [6]Plane = undefined;
    inline for (0..3) |axis| {
        var normal: [3]f32 = @splat(0);
        normal[axis] = 1;
        planes[axis * 2] = .{ .normal = normal, .far = box.center[axis] + box.size[axis] * 0.5 };
        normal[axis] = -1;
        planes[axis * 2 + 1] = .{ .normal = normal, .far = box.size[axis] * 0.5 - box.center[axis] };
    }
    return planes;
}
