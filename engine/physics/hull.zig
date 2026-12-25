const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");
const Matrix = @import("matrix.zig").Matrix;
const Outline = @import("outline.zig").Outline;
const V3 = math.V3;
const splat = math.splat;

pub const max_faces = 24;
/// No solid with that many faces has more corners or edges than this.
const max_points = 2 * max_faces - 4;
const max_edges = 3 * max_faces - 6;

/// Corners nearer to each other than this are one.
const same_point = 1e-3;

/// A solid without dents, with everything that is asked when two of them touch.
pub const Hull = struct {
    points: [max_points]V3,
    point_count: u8,
    faces: [max_faces]Face,
    face_count: u8,
    /// The corners of each face in turn, counterclockwise from outside.
    corners: [max_edges * 2]u8,
    corner_count: u8,
    edges: [max_edges]Edge,
    edge_count: u8,
    /// Each way that some edge goes, once.
    directions: [max_edges]V3,
    direction_count: u8,

    pub const Face = struct {
        normal: V3,
        far: f32,
        first: u8,
        count: u8,
        /// Something else stands in front of it, so nothing can touch it.
        hidden: bool,
    };

    pub const Edge = struct { from: u8, to: u8, faces: [2]u8 };

    pub fn allPoints(self: *const Hull) []const V3 {
        return self.points[0..self.point_count];
    }

    pub fn allFaces(self: *const Hull) []const Face {
        return self.faces[0..self.face_count];
    }

    pub fn allEdges(self: *const Hull) []const Edge {
        return self.edges[0..self.edge_count];
    }

    pub fn allDirections(self: *const Hull) []const V3 {
        return self.directions[0..self.direction_count];
    }

    pub fn cornersOf(self: *const Hull, face: Face) []const u8 {
        return self.corners[face.first..][0..face.count];
    }

    /// Only the line inside a capsule.
    pub fn setLine(self: *Hull, from: V3, to: V3) void {
        self.points[0] = from;
        self.points[1] = to;
        self.point_count = 2;
        self.directions[0] = math.normalize(to - from);
        self.direction_count = if (math.length(to - from) > same_point) 1 else 0;
        self.face_count = 0;
        self.corner_count = 0;
        self.edges[0] = .{ .from = 0, .to = 1, .faces = undefined };
        self.edge_count = 1;
    }

    pub fn setBox(self: *Hull, middle: V3, turned: Matrix, half: [3]f32) void {
        const ways = [3]V3{ turned.x, turned.y, turned.z };
        for (0..8) |corner| {
            var point = middle;
            for (ways, 0..) |way, axis| {
                const side: f32 = if (corner >> @intCast(axis) & 1 == 1) half[axis] else -half[axis];
                point += way * splat(side);
            }
            self.points[corner] = point;
        }

        for (0..6) |face| {
            const axis = face / 2;
            const normal = if (face % 2 == 1) ways[axis] else -ways[axis];
            self.faces[face] = .{
                .normal = normal,
                .far = math.dot(normal, middle) + half[axis],
                .first = @intCast(face * 4),
                .count = 4,
                .hidden = false,
            };
        }

        self.point_count = 8;
        self.face_count = 6;
        self.corners[0..24].* = box_corners;
        self.corner_count = 24;
        self.edges[0..12].* = box_edges;
        self.edge_count = 12;
        self.directions[0..3].* = ways;
        self.direction_count = 3;
    }

    /// Finds the corners of a shape that is given only by its planes: each face is a large square, cut by all other planes.
    pub fn setShape(self: *Hull, shape: physics.Shape) void {
        self.point_count = 0;
        self.face_count = 0;
        self.corner_count = 0;
        self.edge_count = 0;
        self.direction_count = 0;

        const planes = shape.planes[0..@min(shape.planes.len, max_faces)];
        for (planes, 0..) |plane, number| {
            const outline = cutSquare(shape, planes, number) orelse continue;
            self.addFace(plane, outline);
        }
    }

    fn addFace(self: *Hull, plane: physics.Plane, outline: Outline) void {
        const first = self.corner_count;
        for (outline.all()) |place| {
            if (self.corner_count == self.corners.len) break;
            const point = self.findPoint(place) orelse break;
            const is_same = self.corner_count > first and self.corners[self.corner_count - 1] == point;
            if (is_same) continue;
            self.corners[self.corner_count] = point;
            self.corner_count += 1;
        }
        while (self.corner_count > first + 1 and self.corners[self.corner_count - 1] == self.corners[first]) self.corner_count -= 1;

        const count = self.corner_count - first;
        if (count < 3) {
            self.corner_count = first;
            return;
        }

        const face: Face = .{ .normal = plane.normal, .far = plane.far, .first = first, .count = count, .hidden = false };
        self.faces[self.face_count] = face;
        self.face_count += 1;

        const corners = self.cornersOf(face);
        for (corners, 0..) |from, corner| {
            const to = corners[(corner + 1) % count];
            const other = self.findFaceWithSide(to, from) orelse continue;
            self.addEdge(from, to, .{ other, self.face_count - 1 });
        }
    }

    fn findFaceWithSide(self: *const Hull, from: u8, to: u8) ?u8 {
        for (self.allFaces(), 0..) |face, number| {
            const corners = self.cornersOf(face);
            for (corners, 0..) |corner, index| {
                if (corner == from and corners[(index + 1) % corners.len] == to) return @intCast(number);
            }
        }
        return null;
    }

    fn addEdge(self: *Hull, from: u8, to: u8, faces: [2]u8) void {
        if (self.edge_count == self.edges.len) return;
        self.edges[self.edge_count] = .{ .from = from, .to = to, .faces = faces };
        self.edge_count += 1;

        const direction = math.normalize(self.points[to] - self.points[from]);
        for (self.allDirections()) |known| if (@abs(math.dot(known, direction)) > 0.9999) return;
        self.directions[self.direction_count] = direction;
        self.direction_count += 1;
    }

    fn findPoint(self: *Hull, place: V3) ?u8 {
        for (self.allPoints(), 0..) |known, index| {
            if (@reduce(.And, @abs(known - place) < splat(same_point))) return @intCast(index);
        }
        if (self.point_count == self.points.len) return null;
        self.points[self.point_count] = place;
        self.point_count += 1;
        return self.point_count - 1;
    }

    pub fn holds(self: *const Hull, point: V3) bool {
        for (self.allFaces()) |face| if (math.dot(face.normal, point) >= face.far) return false;
        return true;
    }

    /// True when some part of a line is inside.
    pub fn isCrossedBy(self: *const Hull, from: V3, to: V3) bool {
        var inside: Inside = .{};
        for (self.allFaces()) |face| {
            if (!inside.cut(math.dot(face.normal, from) - face.far, math.dot(face.normal, to) - face.far)) return false;
        }
        return true;
    }

    /// The part of a line that is above a face.
    pub fn aboveFace(self: *const Hull, face: Face, from: V3, to: V3) ?[2]V3 {
        var inside: Inside = .{};
        const corners = self.cornersOf(face);
        for (corners, 0..) |corner, number| {
            const start = self.points[corner];
            const end = self.points[corners[(number + 1) % corners.len]];
            const out = math.cross(end - start, face.normal);
            if (!inside.cut(math.dot(from - start, out), math.dot(to - start, out))) return null;
        }
        return .{ from + (to - from) * splat(inside.enters), from + (to - from) * splat(inside.leaves) };
    }

    /// The point of a face that is nearest to `point`.
    pub fn nearestOnFace(self: *const Hull, face: Face, point: V3) V3 {
        const flat = point - face.normal * splat(math.dot(face.normal, point) - face.far);
        const corners = self.cornersOf(face);

        var nearest = flat;
        var nearest_far = std.math.inf(f32);
        for (corners, 0..) |corner, number| {
            const from = self.points[corner];
            const to = self.points[corners[(number + 1) % corners.len]];
            const is_outside = math.dot(flat - from, math.cross(to - from, face.normal)) > 0;
            if (!is_outside) continue;

            const on_edge = nearestOnLine(from, to, flat);
            const far = math.length(on_edge - flat);
            if (far < nearest_far) {
                nearest = on_edge;
                nearest_far = far;
            }
        }
        return nearest;
    }

    pub fn isOnFace(self: *const Hull, face: Face, point: V3) bool {
        const corners = self.cornersOf(face);
        for (corners, 0..) |corner, number| {
            const from = self.points[corner];
            const to = self.points[corners[(number + 1) % corners.len]];
            if (math.dot(point - from, math.cross(to - from, face.normal)) > 0) return false;
        }
        return true;
    }

    pub fn middleOf(self: *const Hull, face: Face) V3 {
        var sum: V3 = @splat(0);
        for (self.cornersOf(face)) |corner| sum += self.points[corner];
        return sum / splat(@floatFromInt(face.count));
    }
};

pub fn nearestOnLine(from: V3, to: V3, point: V3) V3 {
    const way = to - from;
    const square = math.dot(way, way);
    if (square < 1e-12) return from;
    return from + way * splat(math.clamp(math.dot(point - from, way) / square, 0, 1));
}

/// The part of a line that is left, from 0 to 1, when planes cut pieces from it.
const Inside = struct {
    enters: f32 = 0,
    leaves: f32 = 1,

    /// The line starts `from_out` in front of a plane and ends `to_out` in front of it. False when nothing is left.
    fn cut(self: *Inside, from_out: f32, to_out: f32) bool {
        if (from_out > 0 and to_out > 0) return false;
        if (from_out > 0) self.enters = @max(self.enters, from_out / (from_out - to_out));
        if (to_out > 0) self.leaves = @min(self.leaves, from_out / (from_out - to_out));
        return self.enters <= self.leaves;
    }
};

/// The face that lies in one of the planes, or null when the others leave nothing of it.
fn cutSquare(shape: physics.Shape, planes: []const physics.Plane, number: usize) ?Outline {
    const low: V3 = shape.low;
    const high: V3 = shape.high;
    const normal: V3 = planes[number].normal;
    const middle = (low + high) * splat(0.5);
    const on_plane = middle - normal * splat(math.dot(normal, middle) - planes[number].far);

    const side = sideOf(normal);
    const reach = splat(math.length(high - low) + 1);
    const right = side * reach;
    const up = math.cross(normal, side) * reach;

    var outline: Outline = .{};
    for ([4]V3{ -right - up, right - up, right + up, up - right }) |corner| outline.add(on_plane + corner);

    for (planes, 0..) |plane, other| {
        if (other == number) continue;
        const is_same = math.dot(@as(V3, plane.normal), normal) > 0.99999 and @abs(plane.far - planes[number].far) < 1e-4;
        if (is_same and other < number) return null;

        outline.cut(plane.normal, plane.far);
        if (outline.count < 3) return null;
    }
    return outline;
}

/// Some direction that is square to this one, and always the same.
pub fn sideOf(normal: V3) V3 {
    const other: V3 = if (@abs(normal[0]) < 0.6) .{ 1, 0, 0 } else .{ 0, 1, 0 };
    return math.normalize(math.cross(normal, other));
}

/// Corner `n` of a box is on the far side of x, y and z where bits 0, 1 and 2 are set. Faces are -x, +x, -y, +y, -z, +z.
const box_corners = [24]u8{ 0, 4, 6, 2, 1, 3, 7, 5, 0, 1, 5, 4, 2, 6, 7, 3, 0, 2, 3, 1, 4, 5, 7, 6 };

const box_edges: [12]Hull.Edge = edges: {
    @setEvalBranchQuota(10_000);
    var edges: [12]Hull.Edge = undefined;
    var count = 0;
    for (0..24) |here| for (here + 1..24) |there| {
        const from = box_corners[here];
        const to = box_corners[here / 4 * 4 + (here + 1) % 4];
        const goes_back = box_corners[there] == to and box_corners[there / 4 * 4 + (there + 1) % 4] == from;
        if (!goes_back) continue;
        edges[count] = .{ .from = from, .to = to, .faces = .{ here / 4, there / 4 } };
        count += 1;
    };
    break :edges edges;
};
