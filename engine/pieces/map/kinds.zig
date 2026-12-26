//! Things that stand in a map more than once. Their triangles are on the GPU once, and fewer of them for whoever is far away.
const std = @import("std");
const math = @import("math");
const meshes = @import("meshes");
const scene = @import("scene");
const Ball = @import("drawing").Ball;
const Vertex = @import("shaders").Vertex;
const V3 = math.V3;

/// How far each level may be from the shape in the file, in metres.
const offs = [_]f32{ 0, 0.003, 0.01, 0.03 };
/// Nobody sees a mistake of so many pixels.
const smallest_seen = 0.5;

pub const Kinds = struct {
    /// For each kind, all of its materials in all of their levels.
    all: []const []const Portion,
    /// The corners of the triangles, as places among `vertices`.
    indices: []const u32,
    /// Those of the map, and after them the ones that only its far levels have.
    vertices: []const Vertex,

    /// The triangles of one material in one level. It is seen where a pixel shows at least `finest` metres and less than `coarsest`.
    pub const Portion = struct { material: u32, first: u32, count: u32, ball: Ball, finest: f32, coarsest: f32, is_last: bool };

    /// The result lives in `arena`.
    pub fn read(arena: std.mem.Allocator, gpa: std.mem.Allocator, map: scene.Map) !Kinds {
        var reader: Reader = .{ .arena = arena, .gpa = gpa, .map = map };
        try reader.vertices.appendSlice(arena, map.list(.vertices));
        const all = try arena.alloc([]const Portion, map.list(.kinds).len);
        @memset(all, &.{});
        for (map.list(.copies)) |copy| {
            const kind = map.list(.kinds)[copy.kind];
            const is_new = kind.count > 0 and all[copy.kind].len == 0;
            if (is_new) all[copy.kind] = try reader.read(map.list(.parts)[kind.first..][0..kind.count]);
        }
        return .{ .all = all, .indices = reader.indices.items, .vertices = reader.vertices.items };
    }

    /// Where something of a copy is in the world.
    pub fn placed(copy: scene.Copy, position: V3) V3 {
        const right = @as(V3, copy.right) * math.splat(position[0]);
        const up = @as(V3, copy.up) * math.splat(position[1]);
        const back = @as(V3, copy.back) * math.splat(position[2]);
        return @as(V3, copy.position) + right + up + back;
    }
};

/// From the points of one kind to those of all.
const Numbers = struct {
    first: u32,
    count: u32,
    first_new: u32,

    fn of(self: Numbers, point: u32) u32 {
        return if (point < self.count) self.first + point else self.first_new + point - self.count;
    }
};

const Reader = struct {
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    map: scene.Map,
    indices: std.ArrayList(u32) = .empty,
    vertices: std.ArrayList(Vertex) = .empty,

    fn read(self: *Reader, parts: []const scene.Part) ![]const Kinds.Portion {
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();

        const first, const vertices = self.cornersOf(parts);
        const whole = try self.trianglesOf(scratch.allocator(), parts, first);
        const mesh = try meshOf(scratch.allocator(), vertices, whole);
        const thinned = try meshes.thinned(scratch.allocator(), self.gpa, mesh, offs[1..]);
        const numbers: Numbers = .{ .first = first, .count = @intCast(vertices.len), .first_new = @intCast(self.vertices.items.len) };
        for (thinned.new) |new| {
            var vertex = vertices[new.look_of];
            vertex.position = vertices[new.place_of].position;
            try self.vertices.append(self.arena, vertex);
        }

        var portions: std.ArrayList(Kinds.Portion) = .empty;
        for (parts, 0..) |part, group| {
            const ball: Ball = .around(self.map.list(.vertices), self.map.list(.indices)[part.first..][0..part.count]);
            for (offs, 0..) |off, level| {
                const is_last = level + 1 == offs.len;
                const start = self.indices.items.len;
                try self.keep(if (level == 0) whole else thinned.levels[level - 1], @intCast(group), numbers);
                const count = self.indices.items.len - start;
                if (count == 0) break;

                try portions.append(self.arena, .{
                    .material = part.material,
                    .first = @intCast(start),
                    .count = @intCast(count),
                    .ball = ball,
                    .finest = off / smallest_seen,
                    .coarsest = if (is_last) @max(off / smallest_seen, 2 * ball.radius) else offs[level + 1] / smallest_seen,
                    .is_last = is_last,
                });
            }
        }
        return portions.items;
    }

    /// All corners of a kind, and the number of the first one.
    fn cornersOf(self: *const Reader, parts: []const scene.Part) struct { u32, []const Vertex } {
        var first: u32 = std.math.maxInt(u32);
        var last: u32 = 0;
        for (parts) |part| for (self.map.list(.indices)[part.first..][0..part.count]) |corner| {
            first = @min(first, corner);
            last = @max(last, corner);
        };
        return .{ first, self.map.list(.vertices)[first .. last + 1] };
    }

    fn trianglesOf(self: *const Reader, scratch: std.mem.Allocator, parts: []const scene.Part, first: u32) ![]const meshes.Triangle {
        var triangles: std.ArrayList(meshes.Triangle) = .empty;
        for (parts, 0..) |part, group| {
            const indices = self.map.list(.indices)[part.first..][0..part.count];
            for (0..indices.len / 3) |i| {
                const corners = indices[i * 3 ..][0..3];
                const points = .{ corners[0] - first, corners[1] - first, corners[2] - first };
                try triangles.append(scratch, .{ .points = points, .group = @intCast(group) });
            }
        }
        return triangles.items;
    }

    fn meshOf(scratch: std.mem.Allocator, vertices: []const Vertex, triangles: []const meshes.Triangle) !meshes.Mesh {
        const points = try scratch.alloc(V3, vertices.len);
        const places = try scratch.alloc([2]f32, vertices.len);
        const looks = try scratch.alloc([4]u8, vertices.len);
        for (vertices, points, places, looks) |vertex, *point, *place, *look| {
            point.* = vertex.position;
            place.* = vertex.uv;
            look.* = @bitCast(vertex.color);
        }
        return .{ .poses = try scratch.dupe([]const V3, &.{points}), .places = places, .looks = looks, .triangles = triangles, .sides_grow = true };
    }

    fn keep(self: *Reader, triangles: []const meshes.Triangle, group: u32, numbers: Numbers) !void {
        for (triangles) |triangle| {
            if (triangle.group != group) continue;
            for (triangle.points) |point| try self.indices.append(self.arena, numbers.of(point));
        }
    }
};
