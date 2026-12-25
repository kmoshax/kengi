//! Finds the eyes of a model. No file says which triangles they are, but an eye is what moves when somebody looks around.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const parts = @import("parts.zig");
const Parts = parts.Parts;
const Move = parts.Face.Move;
const V3 = math.V3;
const splat = math.splat;

/// How far the edge of an eye is turned away from its middle: the sine of the angle. Drawn eyes are flat, but a wet one is round.
const roundness = 0.75;
/// A pupil is inside of this part of an eye, and what is around it gives way up to the second number.
const pupil = 0.42;
const around_pupil = 0.62;
/// What a pupil loses of its width when it is small.
const narrowed = 0.4;

const Side = enum { left, right };

pub const Eyes = struct {
    /// Three corners for each triangle of both eyes, unless they are made of what eyes are made of and mirror by themselves.
    wet: []const layout.Wet = &.{},
    /// Makes both pupils small.
    narrow: []const Move = &.{},
    /// Between both eyes, in the space of the file.
    middle: ?V3 = null,

    pub fn find(arena: std.mem.Allocator, model: Parts) !Eyes {
        const side_of = try arena.alloc(?Side, model.vertices.len);
        @memset(side_of, null);
        switch (model.gaze.moves) {
            .bones => try heldByEyes(arena, model, side_of),
            .faces => movedByFaces(model, side_of),
        }

        var finding: Finding = .{ .arena = arena, .model = model, .side_of = side_of };
        const left = try finding.addEye(.left) orelse return .{};
        const right = try finding.addEye(.right) orelse return .{};
        return .{ .wet = finding.wet.items, .narrow = finding.narrow.items, .middle = (left.middle + right.middle) * splat(0.5) };
    }
};

/// The bones of the eyes, or whatever hangs on them, hold more than half of the point.
fn heldByEyes(arena: std.mem.Allocator, model: Parts, side_of: []?Side) !void {
    const side_of_node = try arena.alloc(?Side, model.nodes.len);
    for (model.nodes, side_of_node, 0..) |node, *side, n| {
        side.* = if (node.parent) |parent| side_of_node[parent] else null;
        if (model.bones.get(.leftEye) == @as(u16, @intCast(n))) side.* = .left;
        if (model.bones.get(.rightEye) == @as(u16, @intCast(n))) side.* = .right;
    }

    for (model.pieces) |piece| {
        for (model.indices[piece.first..][0..piece.count]) |index| {
            const vertex = model.vertices[index];
            for (std.enums.values(Side)) |side| {
                var held: u32 = 0;
                for (vertex.joints, vertex.weights) |joint, weight| {
                    if (side_of_node[model.joints[piece.first_joint + joint].node] == side) held += weight;
                }
                if (held > 127) side_of[index] = side;
            }
        }
    }
}

/// A look to the side moves them.
fn movedByFaces(model: Parts, side_of: []?Side) void {
    const left_is_plus: bool = model.looks_along == .plus_z;
    for (model.faces) |face| {
        if (face.expression != .lookLeft and face.expression != .lookRight) continue;
        for (face.moves) |move| {
            const is_plus = model.vertices[move.vertex].position[0] > 0;
            side_of[move.vertex] = if (is_plus == left_is_plus) .left else .right;
        }
    }
}

/// The round plate that an eye is drawn on.
const Plate = struct {
    middle: V3,
    front: V3,
    aside: V3,
    above: V3,
    /// From the middle to the edge.
    width: f32,
    height: f32,

    /// Where a point is on it, with 1 at the edge.
    fn placeOf(self: Plate, point: V3) [2]f32 {
        const away = point - self.middle;
        return .{ math.dot(away, self.aside) / self.width, math.dot(away, self.above) / self.height };
    }

    /// Which way the eye would face there if it was round.
    fn normalAt(self: Plate, place: [2]f32) V3 {
        const far = @max(1, @sqrt(place[0] * place[0] + place[1] * place[1]));
        const x = place[0] / far * roundness;
        const y = place[1] / far * roundness;
        return self.aside * splat(x) + self.above * splat(y) + self.front * splat(@sqrt(1 - x * x - y * y));
    }
};

const Finding = struct {
    arena: std.mem.Allocator,
    model: Parts,
    side_of: []?Side,
    wet: std.ArrayList(layout.Wet) = .empty,
    narrow: std.ArrayList(Move) = .empty,

    /// Nothing when there is no such eye.
    fn addEye(self: *Finding, side: Side) !?Plate {
        const plate = self.plateOf(side) orelse return null;
        const first = self.wet.items.len;

        var each: Triangles = .{ .finding = self, .side = side };
        while (each.next()) |triangle| {
            if (self.model.materials[triangle.piece.material].mode.tissue != .none) continue;
            for (triangle.points) |point| {
                const place = plate.placeOf(self.model.vertices[point].position);
                try self.wet.append(self.arena, .{
                    .normal = plate.normalAt(place),
                    .point = point,
                    .place = place,
                    .first_joint = triangle.piece.first_joint,
                    .material = triangle.piece.material,
                });
            }
        }
        try self.addPupil(plate, self.wet.items[first..]);
        return plate;
    }

    fn addPupil(self: *Finding, plate: Plate, points: []const layout.Wet) !void {
        const known = self.narrow.items.len;
        for (points) |corner| {
            const far = @sqrt(corner.place[0] * corner.place[0] + corner.place[1] * corner.place[1]);
            const share = math.clamp((around_pupil - far) / (around_pupil - pupil), 0, 1) * narrowed;
            if (share == 0 or isIn(self.narrow.items[known..], corner.point)) continue;

            const inward = plate.aside * splat(-corner.place[0] * plate.width) + plate.above * splat(-corner.place[1] * plate.height);
            try self.narrow.append(self.arena, .{ .vertex = corner.point, .position = inward * splat(share), .normal = @splat(0) });
        }
    }

    fn isIn(moves: []const Move, vertex: u32) bool {
        for (moves) |move| if (move.vertex == vertex) return true;
        return false;
    }

    fn plateOf(self: *Finding, side: Side) ?Plate {
        var front: V3 = @splat(0);
        var each: Triangles = .{ .finding = self, .side = side };
        while (each.next()) |triangle| {
            const a, const b, const c = self.corners(triangle);
            front += math.cross(b - a, c - a);
        }
        front = math.normalize(front);
        const aside = math.normalize(math.cross(.{ 0, 1, 0 }, front));
        const above = math.cross(front, aside);
        if (math.length(aside) == 0) return null;

        var low: V3 = @splat(std.math.inf(f32));
        var high = -low;
        each = .{ .finding = self, .side = side };
        while (each.next()) |triangle| {
            for (self.corners(triangle)) |at| {
                const place: V3 = .{ math.dot(at, aside), math.dot(at, above), math.dot(at, front) };
                low = @min(low, place);
                high = @max(high, place);
            }
        }
        const middle = (low + high) * splat(0.5);
        const size = (high - low) * splat(0.5);
        if (size[0] < 1e-4 or size[1] < 1e-4) return null;
        return .{
            .middle = aside * splat(middle[0]) + above * splat(middle[1]) + front * splat(middle[2]),
            .front = front,
            .aside = aside,
            .above = above,
            .width = size[0],
            .height = size[1],
        };
    }

    fn corners(self: *const Finding, triangle: Triangles.Triangle) [3]V3 {
        var out: [3]V3 = undefined;
        for (&out, triangle.points) |*corner, point| corner.* = self.model.vertices[point].position;
        return out;
    }
};

/// Every triangle of one eye. What lets light through lies in front of it, such as the light that somebody painted there.
const Triangles = struct {
    finding: *const Finding,
    side: Side,
    piece: usize = 0,
    index: usize = 0,

    const Triangle = struct { piece: parts.Piece, points: [3]u32 };

    fn next(self: *Triangles) ?Triangle {
        const model = self.finding.model;
        while (self.piece < model.pieces.len) : (self.piece += 1) {
            const piece = model.pieces[self.piece];
            const is_seen = piece.seen_by != .self and !model.materials[piece.material].clear();
            while (is_seen and self.index + 3 <= piece.count) {
                const points = model.indices[piece.first + self.index ..][0..3].*;
                self.index += 3;
                const is_eye = for (points) |point| {
                    if (self.finding.side_of[point] != self.side) break false;
                } else true;
                if (is_eye) return .{ .piece = piece, .points = points };
            }
            self.index = 0;
        }
        return null;
    }
};
