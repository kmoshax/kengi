//! Cuts the triangles of a map into small groups that lie close together, so that each view draws only those that it sees.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const scene = @import("scene");
const Ball = @import("drawing").Ball;
const Range = @import("drawing").Things.Range;
const Way = @import("mesh.zig").Way;
const Kinds = @import("kinds.zig").Kinds;
const material_bits = @import("map").layout.material_bits;
const V3 = math.V3;
const Thing = shaders.Thing;

/// Triangles in one group, at most.
const most = 128;

const Triangle = struct { corners: [3]u32, middle: V3 };

pub const Clusters = struct {
    /// The corners of all triangles: those of the kinds, then one group after the other.
    indices: []const u32,
    /// One for each group, and for each copy one for every portion of its kind.
    things: []const Thing,
    /// Those that are drawn in the same way follow each other.
    ranges: std.EnumArray(Way, Range),

    /// `ways` says it for each material. The result lives in `arena`.
    pub fn cut(arena: std.mem.Allocator, map: scene.Map, ways: []const Way, kinds: Kinds) !Clusters {
        var cutter: Cutter = .{ .arena = arena, .vertices = map.list(.vertices), .ways = ways };
        try cutter.indices.appendSlice(arena, kinds.indices);
        var ranges: std.EnumArray(Way, Range) = .initFill(.{});
        for (std.enums.values(Way)) |way| {
            const first = cutter.things.items.len;
            try cutter.cutParts(map, way);
            try cutter.addCopies(map.list(.copies), kinds, way);
            ranges.set(way, .{ .first = @intCast(first), .count = @intCast(cutter.things.items.len - first) });
        }
        return .{ .indices = cutter.indices.items, .things = cutter.things.items, .ranges = ranges };
    }
};

const Cutter = struct {
    arena: std.mem.Allocator,
    vertices: []const shaders.Vertex,
    ways: []const Way,
    indices: std.ArrayList(u32) = .empty,
    things: std.ArrayList(Thing) = .empty,

    fn cutParts(self: *Cutter, map: scene.Map, way: Way) !void {
        for (scene.ownParts(map)) |part| {
            if (self.ways[part.material] != way) continue;
            try self.divide(try self.trianglesOf(map.list(.indices)[part.first..][0 .. part.count / 3 * 3]), part.material);
        }
    }

    /// Copies are counted from 1, because the map itself is the first one. Those that only the game knows have no portions.
    fn addCopies(self: *Cutter, copies: []const scene.Copy, kinds: Kinds, way: Way) !void {
        var number: u32 = 0;
        for (copies) |copy| {
            if (kinds.all[copy.kind].len == 0) continue;
            number += 1;
            const size = math.length(@as(V3, copy.right));
            for (kinds.all[copy.kind]) |portion| {
                if (self.ways[portion.material] != way) continue;
                try self.things.append(self.arena, .{
                    .middle = Kinds.placed(copy, portion.ball.middle),
                    .radius = size * portion.ball.radius,
                    .finest = size * portion.finest,
                    .coarsest = size * portion.coarsest,
                    .first = portion.first,
                    .count = portion.count,
                    .number = number << material_bits | portion.material,
                });
            }
        }
    }

    fn trianglesOf(self: *Cutter, indices: []const u32) ![]Triangle {
        const triangles = try self.arena.alloc(Triangle, indices.len / 3);
        for (triangles, 0..) |*triangle, i| {
            const corners = indices[i * 3 ..][0..3].*;
            var sum: V3 = @splat(0);
            for (corners) |corner| sum += self.vertices[corner].position;
            triangle.* = .{ .corners = corners, .middle = sum / math.splat(3) };
        }
        return triangles;
    }

    /// Halves them where they reach farthest, until each group is small enough. All groups but one are full.
    fn divide(self: *Cutter, triangles: []Triangle, material: u32) !void {
        if (triangles.len == 0) return;
        if (triangles.len <= most) return self.finish(triangles, material);

        var low = triangles[0].middle;
        var high = low;
        for (triangles) |triangle| {
            low = @min(low, triangle.middle);
            high = @max(high, triangle.middle);
        }
        const size: [3]f32 = high - low;
        const axis = std.mem.indexOfMax(f32, &size);
        std.mem.sortUnstable(Triangle, triangles, axis, isBefore);

        const groups = std.math.divCeil(usize, triangles.len, most) catch unreachable;
        const half = groups / 2 * most;
        try self.divide(triangles[0..half], material);
        try self.divide(triangles[half..], material);
    }

    fn isBefore(axis: usize, a: Triangle, b: Triangle) bool {
        return @as([3]f32, a.middle)[axis] < @as([3]f32, b.middle)[axis];
    }

    fn finish(self: *Cutter, triangles: []const Triangle, material: u32) !void {
        const first = self.indices.items.len;
        for (triangles) |triangle| try self.indices.appendSlice(self.arena, &triangle.corners);
        const ball: Ball = .around(self.vertices, self.indices.items[first..]);
        try self.things.append(self.arena, .{
            .middle = ball.middle,
            .radius = ball.radius,
            .coarsest = 2 * ball.radius,
            .first = @intCast(first),
            .count = @intCast(self.indices.items.len - first),
            .number = material,
        });
    }
};
