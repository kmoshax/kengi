//! How open the place around each point of a person is, and to which side.
const std = @import("std");
const hot = @import("hot");
const rays = @import("../rays.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Mesh = @import("mesh.zig").Mesh;
const Point = vectors.Point;
const Rays = rays.Rays;
const V3 = vectors.V3;
const Vertex = @import("mesh.zig").Vertex;
const all = vectors.all;
const kept = vectors.kept;

const skin_ways = 160;
const other_ways = 48;

/// What is inside a mouth is seen while it is open, as `jaw_open` says.
pub const watch = hot.function("tailor.sky.watch", watchNow);

fn watchNow(gpa: Allocator, vertices: []Vertex, mesh: *const Mesh, jaw_open: []const Point, helpers: together.Together) Allocator.Error!void {
    var solid: std.ArrayList([3]u32) = .empty;
    const is_in_mouth = try gpa.alloc(bool, vertices.len);
    @memset(is_in_mouth, false);
    for (mesh.parts) |part| switch (part.tissue) {
        .skin, .eye, .cloth => try solid.appendSlice(gpa, part.triangles),
        .gums, .teeth => {
            try solid.appendSlice(gpa, part.triangles);
            for (part.triangles) |triangle| for (triangle) |corner| {
                is_in_mouth[corner] = true;
            };
        },
        .none, .tears, .lids, .hair => {},
    };

    const closed = try gpa.alloc(Point, vertices.len);
    const talking = try gpa.alloc(Point, vertices.len);
    for (vertices, closed, talking) |*vertex, *resting, *moved| {
        resting.* = kept(vertex.at);
        moved.* = kept(vectors.from(resting.*) + vertex.moved(jaw_open));
    }
    const watching: Watching = .{
        .vertices = vertices,
        .mesh = mesh,
        .jaw_open = jaw_open,
        .is_in_mouth = is_in_mouth,
        .closed = try .init(gpa, closed, solid.items),
        .talking = try .init(gpa, talking, solid.items),
        .above_skin = rays.halfBall(skin_ways),
        .above_cloth = rays.halfBall(other_ways),
        .around_hair = rays.ball(other_ways),
    };
    together.each(helpers, vertices.len, &watching, Watching.look);
    try brightenBuried(gpa, vertices, mesh);
}

const Watching = struct {
    vertices: []Vertex,
    mesh: *const Mesh,
    jaw_open: []const Point,
    is_in_mouth: []const bool,
    closed: Rays,
    talking: Rays,
    above_skin: [skin_ways]V3,
    above_cloth: [other_ways]V3,
    around_hair: [other_ways]V3,

    fn look(self: *const Watching, number: usize) void {
        const vertex = &self.vertices[number];
        const solid = if (self.is_in_mouth[number]) &self.talking else &self.closed;
        const at = vertex.at + (if (self.is_in_mouth[number]) vertex.moved(self.jaw_open) else all(0));
        const axes: Axes = .above(vertex.normal);

        const free = if (number < self.mesh.skin_end)
            axes.count(&self.above_skin, solid, at + vertex.normal * all(0.0004))
        else if (number < self.mesh.hair_end)
            Axes.usual.count(&self.around_hair, solid, at)
        else
            axes.count(&self.above_cloth, solid, at + vertex.normal * all(0.0004));

        const side = if (free.share > 0) free.middle else vertex.normal;
        const way = if (vectors.length(side) > 1e-6) vectors.unit(side) else vectors.up;
        for (vertex.open[0..3], @as([3]f64, way)) |*step, value| step.* = inSteps(value * 0.5 + 0.5);
        vertex.open[3] = inSteps(free.share);
    }

    fn inSteps(share: f64) u8 {
        return @intFromFloat(@floor(share * 255 + 0.5));
    }
};

/// The directions around a point, turned so that z is out of the skin.
const Axes = struct {
    x: V3,
    y: V3,
    z: V3,

    const usual: Axes = .{ .x = .{ 1, 0, 0 }, .y = .{ 0, 1, 0 }, .z = .{ 0, 0, 1 } };
    const reach = 0.4;

    fn above(normal: V3) Axes {
        const x, const y, const z = @as([3]f64, normal);
        const aside: V3 = if (@abs(y) < 0.9) .{ z, 0, -x } else .{ 0, -z, y };
        const right = aside / all(vectors.length(aside));
        return .{ .x = right, .y = vectors.cross(normal, right), .z = normal };
    }

    /// How many of the ways nothing stands in, and where the middle of those is.
    fn count(self: Axes, ways: []const V3, solid: *const Rays, from: V3) struct { share: f64, middle: V3 } {
        var free: f64 = 0;
        var sum = all(0);
        for (ways) |way| {
            const turned = self.x * all(way[0]) + self.y * all(way[1]) + self.z * all(way[2]);
            if (!solid.isFree(from, turned, reach)) continue;
            free += 1;
            sum += turned;
        }
        return .{ .share = free / vectors.float(ways.len), .middle = sum / all(@max(free, 1)) };
    }
};

/// Nobody sees what lies under something else, so it takes after its neighbours. Its darkness would else shine through to them.
fn brightenBuried(gpa: Allocator, vertices: []Vertex, mesh: *const Mesh) !void {
    const buried = 0.06 * 255;
    const Beside = std.AutoArrayHashMapUnmanaged(u32, void);
    var beside: std.AutoArrayHashMapUnmanaged(u32, Beside) = .empty;
    for (mesh.parts) |part| if (part.tissue == .cloth) for (part.triangles) |triangle| {
        for ([3][2]u32{ .{ triangle[0], triangle[1] }, .{ triangle[1], triangle[2] }, .{ triangle[2], triangle[0] } }) |edge| {
            for ([2][2]u32{ edge, .{ edge[1], edge[0] } }) |ends| {
                if (vectors.float(vertices[ends[0]].open[3]) >= buried) continue;
                const entry = try beside.getOrPutValue(gpa, ends[0], .empty);
                try entry.value_ptr.put(gpa, ends[1], {});
            }
        }
    };

    const Found = struct { vertex: u32, open: u8 };
    var found: std.ArrayList(Found) = .empty;
    for (0..4) |_| {
        found.clearRetainingCapacity();
        for (beside.keys(), beside.values()) |vertex, others| {
            var sum: f64 = 0;
            var count: f64 = 0;
            for (others.keys()) |other| {
                const open = vectors.float(vertices[other].open[3]);
                if (open < buried) continue;
                sum += open;
                count += 1;
            }
            if (count > 0) try found.append(gpa, .{ .vertex = vertex, .open = @intFromFloat(@floor(sum / count + 0.5)) });
        }
        for (found.items) |one| {
            vertices[one.vertex].open[3] = one.open;
            _ = beside.swapRemove(one.vertex);
        }
    }
}
