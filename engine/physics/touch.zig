//! Where two solids touch, or will touch if they come a little nearer.
const std = @import("std");
const math = @import("math");
const Hull = @import("hull.zig").Hull;
const hulls = @import("hull.zig");
const Outline = @import("outline.zig").Outline;
const nearestOnLine = hulls.nearestOnLine;
const V3 = math.V3;
const splat = math.splat;

/// An edge must be this much further out than the best face to be chosen, because faces hold more steadily.
const faces_first = 0.004;

/// A line that lies this flat on a face touches it with both ends.
const flat_enough = 0.998;

/// A direction that points this much into a hidden face comes out of something solid.
const into_hidden = 0.05;

/// When the nearest side is hidden, another one counts only if it is at most this much further away. Else there is nothing to touch.
const next_best = 0.04;

pub const Point = struct {
    on_a: V3,
    on_b: V3,
    /// Below zero when they are inside each other.
    apart: f32,
};

pub const Touch = struct {
    /// From `b` to `a`.
    normal: V3 = @splat(0),
    points: [4]Point = undefined,
    count: u8 = 0,

    pub fn all(self: *const Touch) []const Point {
        return self.points[0..self.count];
    }

    /// Points in the same place count once.
    fn add(self: *Touch, point: Point) void {
        for (self.all()) |known| if (math.length(known.on_b - point.on_b) < 1e-3) return;
        self.points[self.count] = point;
        self.count += 1;
    }

    fn one(normal: V3, point: Point) Touch {
        return .{ .normal = normal, .points = .{ point, undefined, undefined, undefined }, .count = 1 };
    }

    fn turnedAround(self: Touch) Touch {
        var other = self;
        other.normal = -self.normal;
        for (other.points[0..other.count], self.all()) |*to, from| to.* = .{ .on_a = from.on_b, .on_b = from.on_a, .apart = from.apart };
        return other;
    }
};

/// The outside of a solid is `radius` away from its hull. Only a line has one.
pub const Solid = struct { hull: *const Hull, radius: f32 };

/// Every point where they are less than `margin` apart. Only faces of `b` may be hidden.
pub fn find(a: Solid, b: Solid, margin: f32) Touch {
    if (a.radius == 0 and b.radius == 0) return hullOnHull(a.hull, b.hull, margin);
    if (b.radius == 0) return lineOnHull(a, b.hull, margin);
    if (a.radius == 0) return lineOnHull(b, a.hull, margin).turnedAround();
    return lineOnLine(a, b, margin);
}

fn lineOnLine(a: Solid, b: Solid, margin: f32) Touch {
    const from = a.hull.points[0];
    const to = a.hull.points[1];
    const other_from = b.hull.points[0];
    const other_to = b.hull.points[1];

    const nearest = nearestOfLines(from, to, other_from, other_to);
    const way = nearest.on_a - nearest.on_b;
    const far = math.length(way);
    if (far - a.radius - b.radius >= margin) return .{};

    const direction = math.normalize(to - from);
    const other_direction = math.normalize(other_to - other_from);
    const normal = if (far > 1e-5) way / splat(far) else squareTo(direction, other_direction);

    const lie_alike = @abs(math.dot(direction, other_direction)) > flat_enough;
    if (!lie_alike) return .one(normal, roundPoint(nearest.on_a, nearest.on_b, normal, a.radius, b.radius));

    var touch: Touch = .{ .normal = normal };
    const start = nearestOnLine(from, to, other_from);
    const end = nearestOnLine(from, to, other_to);
    for ([2]V3{ start, end }) |place| {
        const point = roundPoint(place, nearestOnLine(other_from, other_to, place), normal, a.radius, b.radius);
        if (point.apart < margin) touch.add(point);
    }
    return touch;
}

fn squareTo(a: V3, b: V3) V3 {
    const both = math.cross(a, b);
    return if (math.length(both) > 1e-3) math.normalize(both) else hulls.sideOf(a);
}

fn roundPoint(on_a: V3, on_b: V3, normal: V3, radius_a: f32, radius_b: f32) Point {
    return .{
        .on_a = on_a - normal * splat(radius_a),
        .on_b = on_b + normal * splat(radius_b),
        .apart = math.dot(on_a - on_b, normal) - radius_a - radius_b,
    };
}

fn lineOnHull(line: Solid, hull: *const Hull, margin: f32) Touch {
    const from = line.hull.points[0];
    const to = line.hull.points[1];
    if (hull.isCrossedBy(from, to)) return deepLineOnHull(line, hull, margin);

    const nearest = nearestOnHull(from, to, hull) orelse return .{};
    const far = math.length(nearest.on_a - nearest.on_b);
    if (far - line.radius >= margin) return .{};
    const normal = (nearest.on_a - nearest.on_b) / splat(@max(far, 1e-9));

    for (hull.allFaces()) |face| {
        const lies_flat = !face.hidden and math.dot(face.normal, normal) > flat_enough;
        if (lies_flat) return lineOnFace(line, hull, face, margin);
    }
    return .one(normal, roundPoint(nearest.on_a, nearest.on_b, normal, line.radius, 0));
}

fn lineOnFace(line: Solid, hull: *const Hull, face: Hull.Face, margin: f32) Touch {
    var touch: Touch = .{ .normal = face.normal };
    const cut = hull.aboveFace(face, line.hull.points[0], line.hull.points[1]) orelse return touch;

    for (cut) |place| {
        const apart = math.dot(place, face.normal) - face.far;
        if (apart - line.radius >= margin) continue;
        touch.add(roundPoint(place, place - face.normal * splat(apart), face.normal, line.radius, 0));
    }
    return touch;
}

const Pair = struct { on_a: V3, on_b: V3 };

/// Where a line and a hull that do not cross are nearest: an end above a face, or some edge.
fn nearestOnHull(from: V3, to: V3, hull: *const Hull) ?Pair {
    var nearest: ?Pair = null;
    var nearest_far = std.math.inf(f32);
    var nearest_hidden = std.math.inf(f32);

    for (hull.allFaces()) |face| {
        for ([2]V3{ from, to }) |end| {
            const out = math.dot(face.normal, end) - face.far;
            if (out < 0 or out >= nearest_far or !hull.isOnFace(face, end)) continue;
            if (face.hidden) {
                nearest_hidden = @min(nearest_hidden, out);
                continue;
            }
            nearest = .{ .on_a = end, .on_b = end - face.normal * splat(out) };
            nearest_far = out;
        }
    }

    for (hull.allEdges()) |edge| {
        const pair = nearestOfLines(from, to, hull.points[edge.from], hull.points[edge.to]);
        const way = pair.on_a - pair.on_b;
        const far = math.length(way);
        if (far >= nearest_far) continue;
        if (comesOutOfHidden(hull, way / splat(@max(far, 1e-9)))) {
            nearest_hidden = @min(nearest_hidden, far);
            continue;
        }
        nearest = pair;
        nearest_far = far;
    }
    return if (nearest_far <= nearest_hidden + next_best) nearest else null;
}

fn comesOutOfHidden(hull: *const Hull, normal: V3) bool {
    for (hull.allFaces()) |face| if (face.hidden and math.dot(face.normal, normal) > into_hidden) return true;
    return false;
}

fn deepLineOnHull(line: Solid, hull: *const Hull, margin: f32) Touch {
    const way = wayApart(line.hull, hull, margin) orelse return .{};
    switch (way.how) {
        .face_of_a => unreachable,
        .face_of_b => |face| return lineOnFace(line, hull, hull.faces[face], margin),
        .edges => |directions| {
            const pair = nearestEdges(line.hull, hull, directions, way.normal);
            return .one(way.normal, roundPoint(pair.on_a, pair.on_b, way.normal, line.radius, 0));
        },
    }
}

fn hullOnHull(a: *const Hull, b: *const Hull, margin: f32) Touch {
    const way = wayApart(a, b, margin) orelse return .{};
    switch (way.how) {
        .face_of_b => |face| return hullOnFace(a, b, b.faces[face], margin),
        .face_of_a => |face| return hullOnFace(b, a, a.faces[face], margin).turnedAround(),
        .edges => |directions| {
            const pair = nearestEdges(a, b, directions, way.normal);
            return .one(way.normal, roundPoint(pair.on_a, pair.on_b, way.normal, 0, 0));
        },
    }
}

/// The direction in which two hulls are furthest apart, or least inside each other.
const Way = struct {
    /// From `b` to `a`.
    normal: V3,
    apart: f32,
    how: union(enum) { face_of_a: usize, face_of_b: usize, edges: [2]V3 },
};

/// Null when they are further apart than `margin`, or when `a` is buried where nothing leads out.
fn wayApart(a: *const Hull, b: *const Hull, margin: f32) ?Way {
    var best: ?Way = null;
    var best_hidden = -std.math.inf(f32);

    for (b.allFaces(), 0..) |face, number| {
        const apart = spanOf(a, face.normal).low - face.far;
        if (apart >= margin) return null;
        if (comesOutOfHidden(b, face.normal)) {
            best_hidden = @max(best_hidden, apart);
            continue;
        }
        if (best == null or apart > best.?.apart) best = .{ .normal = face.normal, .apart = apart, .how = .{ .face_of_b = number } };
    }

    for (a.allFaces(), 0..) |face, number| {
        const apart = spanOf(b, face.normal).low - face.far;
        if (apart >= margin) return null;
        const is_better = best == null or apart > best.?.apart + faces_first * 0.25;
        if (is_better and !comesOutOfHidden(b, -face.normal)) {
            best = .{ .normal = -face.normal, .apart = apart, .how = .{ .face_of_a = number } };
        }
    }

    const best_face = if (best) |way| way.apart else -std.math.inf(f32);
    for (a.allDirections()) |along_a| for (b.allDirections()) |along_b| {
        const across = math.cross(along_a, along_b);
        const size = math.length(across);
        const are_parallel = size < 0.02;
        if (are_parallel) continue;

        const normal = across / splat(size);
        const span_a = spanOf(a, normal);
        const span_b = spanOf(b, normal);
        const ways = [2]Way{
            .{ .normal = normal, .apart = span_a.low - span_b.high, .how = .{ .edges = .{ along_a, along_b } } },
            .{ .normal = -normal, .apart = span_b.low - span_a.high, .how = .{ .edges = .{ along_a, along_b } } },
        };
        for (ways) |way| {
            if (way.apart >= margin) return null;
            const is_better = way.apart > best_face + faces_first and (best == null or way.apart > best.?.apart);
            if (is_better and !comesOutOfHidden(b, way.normal)) best = way;
        }
    };

    const way = best orelse return null;
    return if (way.apart >= best_hidden - next_best) way else null;
}

const Span = struct { low: f32, high: f32 };

fn spanOf(hull: *const Hull, direction: V3) Span {
    var span: Span = .{ .low = std.math.inf(f32), .high = -std.math.inf(f32) };
    for (hull.allPoints()) |point| {
        const far = math.dot(direction, point);
        span.low = @min(span.low, far);
        span.high = @max(span.high, far);
    }
    return span;
}

/// The two edges with these directions that look at each other along `normal`.
fn nearestEdges(a: *const Hull, b: *const Hull, directions: [2]V3, normal: V3) Pair {
    const edge_of_a = outermostEdge(a, directions[0], -normal);
    const edge_of_b = outermostEdge(b, directions[1], normal);
    return nearestOfLines(edge_of_a[0], edge_of_a[1], edge_of_b[0], edge_of_b[1]);
}

fn outermostEdge(hull: *const Hull, direction: V3, out: V3) [2]V3 {
    var outermost: [2]V3 = .{ hull.points[0], hull.points[1] };
    var furthest = -std.math.inf(f32);
    for (hull.allEdges()) |edge| {
        const from = hull.points[edge.from];
        const to = hull.points[edge.to];
        if (@abs(math.dot(math.normalize(to - from), direction)) < 0.999) continue;

        const far = math.dot(from + to, out);
        if (far <= furthest) continue;
        furthest = far;
        outermost = .{ from, to };
    }
    return outermost;
}

/// Lays the side of `a` that looks at a face of `b` upon that face, and keeps what is above it.
fn hullOnFace(a: *const Hull, b: *const Hull, face: Hull.Face, margin: f32) Touch {
    var outline: Outline = .{};
    const own = faceAgainst(a, face.normal);
    for (a.cornersOf(own)) |corner| outline.add(a.points[corner]);

    const corners = b.cornersOf(face);
    for (corners, 0..) |corner, number| {
        const start = b.points[corner];
        const end = b.points[corners[(number + 1) % corners.len]];
        const out = math.cross(end - start, face.normal);
        outline.cut(out, math.dot(out, start));
    }

    var found: [outline.points.len]Point = undefined;
    var count: usize = 0;
    for (outline.all()) |place| {
        const apart = math.dot(face.normal, place) - face.far;
        if (apart >= margin) continue;
        found[count] = .{ .on_a = place, .on_b = place - face.normal * splat(apart), .apart = apart };
        count += 1;
    }
    return fourOf(found[0..count], face.normal);
}

fn faceAgainst(hull: *const Hull, normal: V3) Hull.Face {
    var best = hull.faces[0];
    for (hull.allFaces()) |face| {
        if (math.dot(face.normal, normal) < math.dot(best.normal, normal)) best = face;
    }
    return best;
}

/// Four points hold as well as many: the deepest, the one furthest from it, and the widest on both sides of the line between.
fn fourOf(found: []const Point, normal: V3) Touch {
    var touch: Touch = .{ .normal = normal };
    if (found.len <= 4) {
        for (found) |point| touch.add(point);
        return touch;
    }

    var deepest = found[0];
    for (found) |point| {
        if (point.apart < deepest.apart) deepest = point;
    }

    var furthest = found[0];
    for (found) |point| {
        if (math.length(point.on_b - deepest.on_b) > math.length(furthest.on_b - deepest.on_b)) furthest = point;
    }

    const across = math.cross(furthest.on_b - deepest.on_b, normal);
    var left = found[0];
    var right = found[0];
    for (found) |point| {
        if (math.dot(point.on_b, across) < math.dot(left.on_b, across)) left = point;
        if (math.dot(point.on_b, across) > math.dot(right.on_b, across)) right = point;
    }
    for ([4]Point{ deepest, furthest, left, right }) |point| touch.add(point);
    return touch;
}

/// Where two lines between points come nearest to each other.
fn nearestOfLines(from_a: V3, to_a: V3, from_b: V3, to_b: V3) Pair {
    const way_a = to_a - from_a;
    const way_b = to_b - from_b;
    const between = from_a - from_b;
    const square_a = math.dot(way_a, way_a);
    const square_b = math.dot(way_b, way_b);
    const mixed = math.dot(way_a, way_b);
    const along_a = math.dot(way_a, between);
    const along_b = math.dot(way_b, between);

    if (square_a < 1e-10) return .{ .on_a = from_a, .on_b = nearestOnLine(from_b, to_b, from_a) };
    if (square_b < 1e-10) return .{ .on_a = nearestOnLine(from_a, to_a, from_b), .on_b = from_b };

    const size = square_a * square_b - mixed * mixed;
    const are_parallel = size <= 1e-6 * square_a * square_b;
    const part_a = if (are_parallel) 0.5 else math.clamp((mixed * along_b - along_a * square_b) / size, 0, 1);

    const on_b = nearestOnLine(from_b, to_b, from_a + way_a * splat(part_a));
    return .{ .on_a = nearestOnLine(from_a, to_a, on_b), .on_b = on_b };
}
