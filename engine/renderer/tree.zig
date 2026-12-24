//! Sorts a map's triangles into a tree of boxes, so that a ray looks at a few dozen of them instead of all.
const std = @import("std");
const gpu = @import("shaders");
const pack = @import("scene");
const V3 = @import("math").V3;
const Node = gpu.Node;
const Triangle = gpu.Triangle;

pub const Tree = struct {
    nodes: []Node,
    triangles: []Triangle,

    pub fn build(gpa: std.mem.Allocator, m: pack.Map) !Tree {
        const points = m.list(.vertices);
        const order = m.list(.indices);
        var triangles: std.ArrayList(Triangle) = .empty;
        errdefer triangles.deinit(gpa);
        for (m.list(.parts)) |part| {
            var i = part.first;
            while (i + 2 < part.first + part.count) : (i += 3) {
                const a: V3 = points[order[i]].position;
                const b: V3 = points[order[i + 1]].position;
                const d: V3 = points[order[i + 2]].position;
                try triangles.append(gpa, .{ .corner = a, .u = b - a, .v = d - a, .material = part.material });
            }
        }
        var nodes: std.ArrayList(Node) = .empty;
        errdefer nodes.deinit(gpa);
        try nodes.append(gpa, undefined);
        try split(gpa, &nodes, triangles.items, 0, 0, @intCast(triangles.items.len));
        return .{ .nodes = try nodes.toOwnedSlice(gpa), .triangles = try triangles.toOwnedSlice(gpa) };
    }

    pub fn free(self: Tree, gpa: std.mem.Allocator) void {
        gpa.free(self.nodes);
        gpa.free(self.triangles);
    }

    const slots = 12;

    const Bin = struct {
        low: V3 = @splat(std.math.inf(f32)),
        high: V3 = @splat(-std.math.inf(f32)),
        count: u32 = 0,

        fn add(self: *Bin, t: Triangle) void {
            const a: V3 = t.corner;
            inline for (.{ a, a + @as(V3, t.u), a + @as(V3, t.v) }) |x| {
                self.low = @min(self.low, x);
                self.high = @max(self.high, x);
            }
            self.count += 1;
        }

        fn join(self: *Bin, o: Bin) void {
            self.low = @min(self.low, o.low);
            self.high = @max(self.high, o.high);
            self.count += o.count;
        }

        /// How likely a ray is to come here, times what it has to look at.
        fn cost(self: Bin) f32 {
            if (self.count == 0) return 0;
            const d = self.high - self.low;
            return (d[0] * d[1] + d[1] * d[2] + d[2] * d[0]) * @as(f32, @floatFromInt(self.count));
        }
    };

    fn slot(self: Triangle, axis: usize, start: f32, wide: f32) usize {
        const m: [3]f32 = middle(self);
        return @min(slots - 1, @as(usize, @intFromFloat(@max(0, (m[axis] - start) / wide * slots))));
    }

    fn middle(self: Triangle) V3 {
        return @as(V3, self.corner) + (@as(V3, self.u) + @as(V3, self.v)) * @as(V3, @splat(1.0 / 3.0));
    }

    fn split(gpa: std.mem.Allocator, nodes: *std.ArrayList(Node), all: []Triangle, node: u32, from: u32, to: u32) !void {
        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        var near = low;
        var far = high;
        for (all[from..to]) |t| {
            const a: V3 = t.corner;
            inline for (.{ a, a + @as(V3, t.u), a + @as(V3, t.v) }) |x| {
                low = @min(low, x);
                high = @max(high, x);
            }
            near = @min(near, middle(t));
            far = @max(far, middle(t));
        }
        nodes.items[node] = .{ .low = low, .high = high, .first = from, .count = to - from };
        if (to - from <= 4) return;
        // Try 12 places along each axis, and take the one where a ray would have the least to look at.
        const wide: [3]f32 = far - near;
        const start: [3]f32 = near;
        var best: f32 = std.math.inf(f32);
        var axis: usize = 0;
        var at: usize = 0;
        for (0..3) |k| {
            if (wide[k] < 1e-5) continue;
            var bins: [slots]Bin = @splat(.{});
            for (all[from..to]) |t| bins[slot(t, k, start[k], wide[k])].add(t);
            var right: [slots]f32 = undefined;
            var sum: Bin = .{};
            var i: usize = slots;
            while (i > 0) {
                i -= 1;
                sum.join(bins[i]);
                right[i] = sum.cost();
            }
            sum = .{};
            for (0..slots - 1) |j| {
                sum.join(bins[j]);
                const cost = sum.cost() + right[j + 1];
                if (sum.count > 0 and sum.count < to - from and cost < best) {
                    best = cost;
                    axis = k;
                    at = j;
                }
            }
        }
        var half = from + (to - from) / 2;
        if (best < std.math.inf(f32)) {
            half = from;
            for (from..to) |i| if (slot(all[i], axis, start[axis], wide[axis]) <= at) {
                std.mem.swap(Triangle, &all[i], &all[half]);
                half += 1;
            };
        }
        const children: u32 = @intCast(nodes.items.len);
        try nodes.appendNTimes(gpa, undefined, 2);
        nodes.items[node].first = children;
        nodes.items[node].count = 0;
        try split(gpa, nodes, all, children, from, half);
        try split(gpa, nodes, all, children + 1, half, to);
    }
};
