//! Things that stand in a map more than once. Their triangles are on the GPU once, and fewer of them for whoever is far away.
const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const meshes = @import("meshes");
const scene = @import("scene");
const Ball = @import("balls").Ball;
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

    pub const levels = offs.len;

    /// The triangles of one material in one level. It is seen where a pixel shows at least `finest` metres and less than `coarsest`.
    pub const Portion = struct { material: u32, first: u32, count: u32, ball: Ball, finest: f32, coarsest: f32, level: u8, is_last: bool };

    /// Works on all of them at the same time. The result lives in `arena`.
    pub fn read(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, map: scene.Map) !Kinds {
        const used = try usedIn(gpa, map);
        defer gpa.free(used);
        const thinned = try gpa.alloc(error{OutOfMemory}!Thinned, used.len);
        defer gpa.free(thinned);

        var group: std.Io.Group = .init;
        defer group.cancel(io);
        for (used, thinned) |kind, *result| group.async(io, thinInto, .{ arena, gpa, map, kind, result });
        try group.await(io);
        return joined(arena, map, used, thinned);
    }

    fn thinInto(arena: std.mem.Allocator, gpa: std.mem.Allocator, map: scene.Map, kind: u32, result: *error{OutOfMemory}!Thinned) void {
        result.* = thin(arena, gpa, map, kind);
    }

    /// In the order in which the copies name them. Those that only the game knows have no parts.
    fn usedIn(gpa: std.mem.Allocator, map: scene.Map) ![]const u32 {
        const kinds = map.list(.kinds);
        var is_used: std.DynamicBitSetUnmanaged = try .initEmpty(gpa, kinds.len);
        defer is_used.deinit(gpa);
        var used: std.ArrayList(u32) = .empty;
        errdefer used.deinit(gpa);
        for (map.list(.copies)) |copy| {
            if (kinds[copy.kind].count == 0 or is_used.isSet(copy.kind)) continue;
            is_used.set(copy.kind);
            try used.append(gpa, copy.kind);
        }
        return used.toOwnedSlice(gpa);
    }

    /// Each kind counts as if it was the only one, so what is new in it moves behind what is new in those before it.
    fn joined(arena: std.mem.Allocator, map: scene.Map, used: []const u32, thinned: []const error{OutOfMemory}!Thinned) !Kinds {
        const known = map.list(.vertices).len;
        const all = try arena.alloc([]const Portion, map.list(.kinds).len);
        @memset(all, &.{});
        var indices: std.ArrayList(u32) = .empty;
        var vertices: std.ArrayList(Vertex) = .empty;
        try vertices.appendSlice(arena, map.list(.vertices));

        for (used, thinned) |kind, result| {
            const one = try result;
            for (one.portions) |*portion| portion.first += @intCast(indices.items.len);
            all[kind] = one.portions;

            const new_before: u32 = @intCast(vertices.items.len - known);
            try indices.ensureUnusedCapacity(arena, one.indices.len);
            for (one.indices) |index| indices.appendAssumeCapacity(if (index < known) index else index + new_before);
            try vertices.appendSlice(arena, one.new);
        }
        return .{ .all = all, .indices = indices.items, .vertices = vertices.items };
    }

    /// Where something of a copy is in the world.
    pub fn placed(copy: scene.Copy, position: V3) V3 {
        const right = @as(V3, copy.right) * math.splat(position[0]);
        const up = @as(V3, copy.up) * math.splat(position[1]);
        const back = @as(V3, copy.back) * math.splat(position[2]);
        return @as(V3, copy.position) + right + up + back;
    }
};

/// One kind by itself.
const Thinned = struct {
    portions: []Kinds.Portion,
    indices: []const u32,
    /// They come right behind those of the map.
    new: []const Vertex,
};

/// The result lives in `arena`.
pub const thin = hot.function("map.thin", thinNow);

fn thinNow(arena: std.mem.Allocator, gpa: std.mem.Allocator, map: scene.Map, kind: u32) error{OutOfMemory}!Thinned {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const about = map.list(.kinds)[kind];
    var reader: Reader = .{ .arena = arena, .scratch = scratch.allocator(), .gpa = gpa, .map = map };
    return reader.read(map.list(.parts)[about.first..][0..about.count]);
}

/// From the points of one kind to those of the map.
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
    scratch: std.mem.Allocator,
    gpa: std.mem.Allocator,
    map: scene.Map,
    indices: std.ArrayList(u32) = .empty,

    fn read(self: *Reader, parts: []const scene.Part) !Thinned {
        const first, const vertices = self.cornersOf(parts);
        const whole = try self.trianglesOf(parts, first);
        const mesh = try self.meshOf(vertices, whole);
        const thinned = try meshes.thinned(self.scratch, self.gpa, mesh, offs[1..]);
        const numbers: Numbers = .{ .first = first, .count = @intCast(vertices.len), .first_new = @intCast(self.map.list(.vertices).len) };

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
                    .level = @intCast(level),
                    .is_last = is_last,
                });
            }
        }
        return .{ .portions = portions.items, .indices = self.indices.items, .new = try self.newVertices(vertices, thinned.new) };
    }

    fn newVertices(self: *const Reader, vertices: []const Vertex, points: []const meshes.NewPoint) ![]const Vertex {
        const new = try self.arena.alloc(Vertex, points.len);
        for (points, new) |point, *vertex| {
            vertex.* = vertices[point.look_of];
            vertex.position = vertices[point.place_of].position;
        }
        return new;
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

    fn trianglesOf(self: *const Reader, parts: []const scene.Part, first: u32) ![]const meshes.Triangle {
        var triangles: std.ArrayList(meshes.Triangle) = .empty;
        for (parts, 0..) |part, group| {
            const indices = self.map.list(.indices)[part.first..][0..part.count];
            for (0..indices.len / 3) |i| {
                const corners = indices[i * 3 ..][0..3];
                const points = .{ corners[0] - first, corners[1] - first, corners[2] - first };
                try triangles.append(self.scratch, .{ .points = points, .group = @intCast(group) });
            }
        }
        return triangles.items;
    }

    fn meshOf(self: *const Reader, vertices: []const Vertex, triangles: []const meshes.Triangle) !meshes.Mesh {
        const points = try self.scratch.alloc(V3, vertices.len);
        const places = try self.scratch.alloc([2]f32, vertices.len);
        const looks = try self.scratch.alloc([4]u8, vertices.len);
        for (vertices, points, places, looks) |vertex, *point, *place, *look| {
            point.* = vertex.position;
            place.* = vertex.uv;
            look.* = @bitCast(vertex.color);
        }
        return .{ .poses = try self.scratch.dupe([]const V3, &.{points}), .places = places, .looks = looks, .triangles = triangles, .sides_grow = true };
    }

    fn keep(self: *Reader, triangles: []const meshes.Triangle, group: u32, numbers: Numbers) !void {
        for (triangles) |triangle| {
            if (triangle.group != group) continue;
            for (triangle.points) |point| try self.indices.append(self.arena, numbers.of(point));
        }
    }
};
