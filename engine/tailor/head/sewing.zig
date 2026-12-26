//! Sews a head onto a body. Both come from somewhere else and have a neck of their own: both are cut by a plane, the skin of the body is
//! pulled onto the skin of the head around it, and a thin ring joins them. From then on nobody can tell that there were two.
const std = @import("std");
const hot = @import("hot");
const bones = @import("../bones.zig");
const cutting = @import("cut.zig");
const face_kit = @import("../scans/face_kit.zig");
const obj = @import("../scans/obj.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Corner = obj.Corner;
const Cut = cutting.Cut;
const Holds = bones.Holds;
const Naked = @import("../scans/make_human.zig").Naked;
const Place = vectors.Place;
const Point = vectors.Point;
const Polygons = obj.Polygons;
const Rays = @import("../rays.zig").Rays;
const V3 = vectors.V3;
const all = vectors.all;
const dot = vectors.dot;
const from = vectors.from;
const kept = vectors.kept;
const smooth = vectors.smooth;

pub const Sewn = struct {
    points: []const Point,
    places: []const Place,
    /// What is left of the head's polygons, under the same numbers.
    head: Polygons,
    body: Polygons,
    /// Nothing for points that the head alone decides about.
    holds: []const ?Holds,
    upper: Cut,
    plane: Plane,

    /// How all points move when those of the head do. The neck does not move where it is sewn.
    pub fn followed(self: *const Sewn, gpa: Allocator, moves: []const Point) ![]const Point {
        const of_head = try self.upper.moves(gpa, moves);
        const out = try gpa.alloc(Point, self.points.len);
        @memset(out, @splat(0));
        for (out[0..of_head.len], of_head, self.points[0..of_head.len]) |*move, known, point| {
            const share = smooth(0, fade, self.plane.above(from(point)) - ring / 2.0);
            move.* = kept(from(known) * all(share));
        }
        return out;
    }
};

/// Where the neck is cut: so far above its joint, and lower in front.
const Plane = struct {
    neck: V3,

    const height = 0.025;
    const up = vectors.unit(.{ 0, 1, 0.35 });

    fn above(self: Plane, at: V3) f64 {
        return dot(at - self.neck, up);
    }
};

/// The ring is so high.
const ring = 0.004;
/// Skin of the body goes over into the neck of the head within so much, and faces begin to show within so much.
const pull = 0.07;
const fade = 0.05;

pub const sew = hot.function("tailor.sewing.sew", sewNow);

fn sewNow(gpa: Allocator, points: []const Point, places: []const Place, polygons: Polygons, naked: *const Naked) Allocator.Error!Sewn {
    const plane: Plane = .{ .neck = naked.joints.at(.neck) + V3{ 0, Plane.height, 0 } };

    const upper = try cutting.above(gpa, points, places, polygons, OfHead{ .plane = plane });
    const pulled = try pullOver(gpa, points, polygons, naked, plane);
    const lower = try cutting.above(gpa, pulled, naked.places, naked.polygons, OfBody{ .plane = plane });

    const all_points = try std.mem.concat(gpa, Point, &.{ upper.points, lower.points });
    const holds_of_body = try lower.holds(gpa, naked.holds);
    const holds = try gpa.alloc(?Holds, all_points.len);
    try holdNeck(gpa, holds[0..upper.points.len], &upper, polygons, lower.points, holds_of_body, plane);
    for (holds[upper.points.len..], holds_of_body) |*to, known| to.* = known;

    return .{
        .points = all_points,
        .places = try std.mem.concat(gpa, Place, &.{ upper.places, lower.places }),
        .head = upper.polygons,
        .body = try sewnBody(gpa, all_points, &upper, &lower, plane),
        .holds = holds,
        .upper = upper,
        .plane = plane,
    };
}

/// Only the skin of a head is cut. Its throat stays whole.
const OfHead = struct {
    plane: Plane,

    pub fn height(self: OfHead, point: Point, polygon: usize) f64 {
        return if (face_kit.isSkin(polygon)) self.plane.above(from(point)) - ring / 2.0 else 1;
    }
};

const OfBody = struct {
    plane: Plane,

    pub fn height(self: OfBody, point: Point, _: usize) f64 {
        return -self.plane.above(from(point)) - ring / 2.0;
    }
};

/// Brings the skin of the body near the cut onto the skin of the head, along lines out of the middle of the neck.
fn pullOver(gpa: Allocator, head: []const Point, polygons: Polygons, naked: *const Naked, plane: Plane) ![]const Point {
    const outside: Rays = try .init(gpa, head, try skinOf(gpa, polygons));
    const up = vectors.unit(naked.joints.at(.head) - naked.joints.at(.neck));
    const reach = 0.25;

    const pulled = try gpa.dupe(Point, naked.points);
    for (pulled) |*point| {
        const at = from(point.*);
        const middle = plane.neck + up * all(dot(at - plane.neck, up));
        const out = at - middle;
        // The shoulders stay as they are.
        const share = smooth(pull, 0.01, @abs(plane.above(at))) * smooth(0.12, 0.075, vectors.length(out));
        if (share == 0) continue;

        const way = vectors.unit(out);
        const hit = outside.hit(middle + way * all(reach), -way, reach) orelse continue;
        const goal = middle + way * all(reach - hit.far);
        point.* = kept(at + (goal - at) * all(share));
    }
    return pulled;
}

fn skinOf(gpa: Allocator, polygons: Polygons) ![]const [3]u32 {
    var triangles: std.ArrayList([3]u32) = .empty;
    for (0..polygons.ends.len) |number| {
        if (face_kit.isSkin(number)) try obj.fan(gpa, &triangles, polygons.of(number));
    }
    return triangles.items;
}

/// Close to the cut the neck of the head is held like the body below it.
fn holdNeck(
    gpa: Allocator,
    holds: []?Holds,
    upper: *const Cut,
    polygons: Polygons,
    body: []const Point,
    holds_of_body: []const Holds,
    plane: Plane,
) !void {
    const is_skin = try gpa.alloc(bool, holds.len);
    @memset(is_skin[0..upper.known], false);
    @memset(is_skin[upper.known..], true);
    for (0..polygons.ends.len) |number| if (face_kit.isSkin(number)) for (polygons.of(number)) |corner| {
        is_skin[corner.point] = true;
    };

    const near = 0.02;
    var edge: std.ArrayList(u32) = .empty;
    for (body, 0..) |point, i| if (@abs(plane.above(from(point))) < near) try edge.append(gpa, @intCast(i));

    for (holds, upper.points, is_skin) |*to, point, belongs| {
        to.* = null;
        if (!belongs or plane.above(from(point)) > fade) continue;

        var nearest = std.math.inf(f64);
        for (edge.items) |other| {
            const far = vectors.distance(from(body[other]), from(point));
            if (far >= nearest) continue;
            nearest = far;
            to.* = holds_of_body[other];
        }
    }
}

/// The polygons of the body after those of the head, and the ring that joins them.
fn sewnBody(gpa: Allocator, points: []const Point, upper: *const Cut, lower: *const Cut, plane: Plane) !Polygons {
    const moved: Moved = .{ .points = @intCast(upper.points.len), .places = @intCast(upper.places.len) };
    var body: Polygons.Making = .{};
    for (0..lower.polygons.ends.len) |number| {
        for (lower.polygons.of(number)) |corner| try body.corners.append(gpa, moved.corner(corner));
        try body.end(gpa);
    }

    const below = try gpa.dupe(Corner, lower.edge);
    for (below) |*corner| corner.* = moved.corner(corner.*);
    try addRing(gpa, &body, try .init(gpa, points, upper.edge, plane), try .init(gpa, points, below, plane));
    return body.done();
}

const Moved = struct {
    points: u32,
    places: u32,

    fn corner(self: Moved, known: Corner) Corner {
        return .{ .point = known.point + self.points, .place = known.place + self.places };
    }
};

/// Points in their order around the neck.
const Loop = struct {
    stops: []const Stop,

    const Stop = struct { corner: Corner, angle: f64 };

    fn init(gpa: Allocator, points: []const Point, corners: []const Corner, plane: Plane) !Loop {
        const side = vectors.unit(vectors.cross(Plane.up, .{ 0, 0, 1 }));
        const ahead = vectors.cross(side, Plane.up);
        const stops = try gpa.alloc(Stop, corners.len);
        for (stops, corners) |*stop, corner| {
            const way = from(points[corner.point]) - plane.neck;
            stop.* = .{ .corner = corner, .angle = std.math.atan2(dot(way, side), dot(way, ahead)) };
        }
        std.mem.sort(Stop, stops, {}, comesFirst);
        return .{ .stops = stops };
    }

    fn comesFirst(_: void, a: Stop, b: Stop) bool {
        return a.angle < b.angle;
    }

    /// After the last one it goes around again.
    fn at(self: Loop, number: usize) Stop {
        var stop = self.stops[number % self.stops.len];
        if (number >= self.stops.len) stop.angle += 2 * std.math.pi;
        return stop;
    }
};

/// Triangles between two loops. The ring is thin, and has the picture of the skin above it.
fn addRing(gpa: Allocator, body: *Polygons.Making, above: Loop, below: Loop) !void {
    var high: usize = 0;
    var low: usize = 0;
    while (high < above.stops.len or low < below.stops.len) {
        const here = above.at(high).corner;
        const underneath: Corner = .{ .point = below.at(low).corner.point, .place = here.place };
        const goes_above = low >= below.stops.len or
            (high < above.stops.len and above.at(high + 1).angle < below.at(low + 1).angle);

        if (goes_above) high += 1 else low += 1;
        const next: Corner = if (goes_above) above.at(high).corner else .{ .point = below.at(low).corner.point, .place = here.place };
        try body.add(gpa, &.{ here, underneath, next });
    }
}
