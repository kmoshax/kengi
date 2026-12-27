const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const V3 = @import("math").V3;
const layout = @import("map").layout;
const Node = layout.Node;
const Triangle = layout.Triangle;
const Way = @import("cutting.zig").Way;
const Kinds = @import("kinds.zig").Kinds;

/// A box with this few triangles is not divided any further.
const few = 4;
comptime {
    std.debug.assert(few < 1 << layout.count_bits);
}
/// How many places along each axis are tried for dividing a box.
const slot_count = 12;

/// Boxes in boxes around a map's triangles, so that a ray looks at a few dozen of them instead of all. Only what is whole is in
/// it: through all else most light goes.
pub const Tree = struct {
    nodes: []Node,
    triangles: []Triangle,

    /// The result lives in `arena`.
    pub fn build(arena: std.mem.Allocator, map: scene.Map, ways: []const Way, kinds: Kinds) !Tree {
        const triangles = try readTriangles(arena, map, ways, kinds);
        var builder: Builder = .{ .arena = arena, .triangles = triangles };
        try builder.nodes.append(arena, undefined);
        try builder.divide(0, 0, triangles.len);
        return .{ .nodes = builder.nodes.items, .triangles = triangles };
    }
};

/// Rays see the roughest form of a copy, and of a large map only what is seen from far away.
fn readTriangles(arena: std.mem.Allocator, map: scene.Map, ways: []const Way, kinds: Kinds) ![]Triangle {
    const vertices = map.list(.vertices);
    var triangles: std.ArrayList(Triangle) = .empty;

    const cells = map.list(.cells);
    for (scene.ownParts(map), 0..) |part, number| {
        const is_detail = for (cells) |cell| {
            if (number -% cell.near.first < cell.near.count) break true;
        } else false;
        if (is_detail or ways[part.material] != .whole) continue;
        const indices = map.list(.indices)[part.first..][0..part.count];
        for (0..indices.len / 3) |i| {
            var corners: [3]V3 = undefined;
            for (&corners, indices[i * 3 ..][0..3]) |*corner, index| corner.* = vertices[index].position;
            try triangles.append(arena, triangleOf(corners, part.material));
        }
    }
    if (cells.len == 0) for (map.list(.copies)) |copy| for (kinds.all[copy.kind]) |portion| {
        if (!portion.is_last or ways[portion.material] != .whole) continue;
        const indices = kinds.indices[portion.first..][0..portion.count];
        for (0..indices.len / 3) |i| {
            var corners: [3]V3 = undefined;
            for (&corners, indices[i * 3 ..][0..3]) |*corner, index| corner.* = Kinds.placed(copy, kinds.vertices[index].position);
            try triangles.append(arena, triangleOf(corners, portion.material));
        }
    };
    return triangles.items;
}

fn triangleOf(corners: [3]V3, material: u32) Triangle {
    return .{ .corner = corners[0], .u = corners[1] - corners[0], .v = corners[2] - corners[0], .material = material };
}

const Bounds = struct {
    low: V3 = @splat(std.math.inf(f32)),
    high: V3 = @splat(-std.math.inf(f32)),
    count: usize = 0,

    fn addPoint(self: *Bounds, point: V3) void {
        self.low = @min(self.low, point);
        self.high = @max(self.high, point);
    }

    fn add(self: *Bounds, triangle: Triangle) void {
        const corner: V3 = triangle.corner;
        self.addPoint(corner);
        self.addPoint(corner + @as(V3, triangle.u));
        self.addPoint(corner + @as(V3, triangle.v));
        self.count += 1;
    }

    fn join(self: *Bounds, other: Bounds) void {
        self.low = @min(self.low, other.low);
        self.high = @max(self.high, other.high);
        self.count += other.count;
    }

    /// How likely a ray is to come here, times what it has to look at.
    fn cost(self: Bounds) f32 {
        if (self.count == 0) return 0;
        const size = self.high - self.low;
        const surface = size[0] * size[1] + size[1] * size[2] + size[2] * size[0];
        return surface * @as(f32, @floatFromInt(self.count));
    }
};

/// Cuts a box along one axis. Triangles are told apart by their middles.
const Cut = struct {
    axis: usize,
    start: f32,
    length: f32,
    /// The last slot on the near side.
    slot: usize = 0,
    cost: f32 = std.math.inf(f32),

    fn slotOf(self: Cut, triangle: Triangle) usize {
        const middle: [3]f32 = middleOf(triangle);
        const part = (middle[self.axis] - self.start) / self.length;
        return @min(slot_count - 1, @as(usize, @intFromFloat(@max(0, part * slot_count))));
    }
};

fn middleOf(triangle: Triangle) V3 {
    return @as(V3, triangle.corner) + (@as(V3, triangle.u) + @as(V3, triangle.v)) * @as(V3, @splat(1.0 / 3.0));
}

const Builder = struct {
    arena: std.mem.Allocator,
    triangles: []Triangle,
    nodes: std.ArrayList(Node) = .empty,

    /// Fills in a node for the triangles from `first` to `end`, and all nodes below it.
    fn divide(self: *Builder, node: usize, first: usize, end: usize) !void {
        const inside = self.triangles[first..end];
        var bounds: Bounds = .{};
        for (inside) |triangle| bounds.add(triangle);
        self.nodes.items[node] = .{ .low = bounds.low, .high = bounds.high, .first = @intCast(first), .count = @intCast(inside.len) };
        if (inside.len <= few) return;

        const half = first + (if (bestCut(inside)) |cut| sort(inside, cut) else inside.len / 2);
        const children = self.nodes.items.len;
        try self.nodes.appendNTimes(self.arena, undefined, 2);
        self.nodes.items[node].first = @intCast(children);
        self.nodes.items[node].count = 0;
        try self.divide(children, first, half);
        try self.divide(children + 1, half, end);
    }

    /// The cut after which a ray would have the least to look at.
    fn bestCut(triangles: []const Triangle) ?Cut {
        var middles: Bounds = .{};
        for (triangles) |triangle| middles.addPoint(middleOf(triangle));
        const start: [3]f32 = middles.low;
        const length: [3]f32 = middles.high - middles.low;

        var best: ?Cut = null;
        for (0..3) |axis| {
            if (length[axis] < 1e-5) continue;
            const cut = bestAlong(triangles, .{ .axis = axis, .start = start[axis], .length = length[axis] });
            const is_better = cut.cost < if (best) |known| known.cost else std.math.inf(f32);
            if (is_better) best = cut;
        }
        return best;
    }

    fn bestAlong(triangles: []const Triangle, along: Cut) Cut {
        var slots: [slot_count]Bounds = @splat(.{});
        for (triangles) |triangle| slots[along.slotOf(triangle)].add(triangle);

        // What everything from each slot on costs.
        var cost_from: [slot_count]f32 = undefined;
        var far: Bounds = .{};
        var slot: usize = slot_count;
        while (slot > 0) {
            slot -= 1;
            far.join(slots[slot]);
            cost_from[slot] = far.cost();
        }

        var best = along;
        var near: Bounds = .{};
        for (slots[0 .. slot_count - 1], 0..) |bounds, last| {
            near.join(bounds);
            const divides = near.count > 0 and near.count < triangles.len;
            const cost = near.cost() + cost_from[last + 1];
            if (!divides or cost >= best.cost) continue;
            best.cost = cost;
            best.slot = last;
        }
        return best;
    }

    /// Brings the triangles on the near side to the front, and counts them.
    fn sort(triangles: []Triangle, cut: Cut) usize {
        var count: usize = 0;
        for (triangles) |*triangle| {
            const is_near = cut.slotOf(triangle.*) <= cut.slot;
            if (!is_near) continue;
            std.mem.swap(Triangle, triangle, &triangles[count]);
            count += 1;
        }
        return count;
    }
};
