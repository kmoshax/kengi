const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const physics = @import("physics");
const Solid = @import("scene.zig").Solid;
const V3 = math.V3;

/// The solid shapes of a map file, as a part of the world.
pub const Solids = struct {
    list: []const Solid = &.{},
    planes: []const physics.Plane = &.{},
    /// Boxes in boxes around the shapes, so that a question looks at a few dozen of them instead of all. The first holds everything.
    groups: []const Group = &.{},

    pub fn near(self: Solids, low: V3, high: V3, found: *physics.Near) void {
        var walls = self.between(low, high);
        while (walls.next()) |shape| found.addShape(shape);
    }

    /// Everything that reaches between two corners, one after another.
    pub fn between(self: Solids, low: V3, high: V3) Between {
        return .{ .all = self, .open = .from(self.groups), .low = low, .high = high };
    }

    pub const Between = struct {
        all: Solids,
        open: Open,
        low: V3,
        high: V3,
        /// What is left of the last group.
        list: []const Solid = &.{},

        pub fn next(self: *Between) ?physics.Shape {
            while (true) {
                for (self.list, 1..) |solid, count| {
                    if (areApart(solid.low, solid.high, self.low, self.high)) continue;
                    self.list = self.list[count..];
                    return self.all.shapeOf(solid);
                }
                self.list = self.nextList() orelse return null;
            }
        }

        fn nextList(self: *Between) ?[]const Solid {
            while (self.open.next()) |group| {
                if (areApart(group.low, group.high, self.low, self.high)) continue;
                if (group.count > 0) return self.all.list[group.first..][0..group.count];
                self.open.add(&self.all.groups[group.first]);
                self.open.add(&self.all.groups[group.first + 1]);
            }
            return null;
        }
    };

    pub fn distance(self: Solids, from: V3, direction: V3, reach: f32) ?f32 {
        var nearest = reach;
        var open: Open = .from(self.groups);
        while (open.next()) |group| {
            const away = distanceTo(group, from, direction) orelse continue;
            if (away >= nearest) continue;
            if (group.count == 0) {
                self.openInOrder(&open, group.first, from, direction);
            } else for (self.list[group.first..][0..group.count]) |solid| {
                if (solid.planes.lets_rays_through) continue;
                nearest = @min(nearest, physics.rayShape(from, direction, self.shapeOf(solid), nearest) orelse continue);
            }
        }
        return if (nearest < reach) nearest else null;
    }

    /// The nearer of two groups is looked at first, because what is found there often hides the other.
    fn openInOrder(self: Solids, open: *Open, first: u32, from: V3, direction: V3) void {
        const pair = self.groups[first..][0..2];
        const never = std.math.inf(f32);
        const second_is_nearer = (distanceTo(&pair[1], from, direction) orelse never) < (distanceTo(&pair[0], from, direction) orelse never);
        open.add(&pair[@intFromBool(!second_is_nearer)]);
        open.add(&pair[@intFromBool(second_is_nearer)]);
    }

    fn shapeOf(self: Solids, solid: Solid) physics.Shape {
        return .{ .low = solid.low, .high = solid.high, .planes = self.planes[solid.first..][0..solid.planes.count], .stuff = solid.stuff };
    }
};

/// A box around some shapes, or around two other groups.
pub const Group = extern struct {
    low: [3]f32,
    /// Its first shape, or the first of the two groups in it.
    first: u32,
    high: [3]f32,
    /// How many shapes. 0 when there are groups in it.
    count: u32,
};

/// Puts shapes that are close to each other side by side, and writes the groups around them. Gives how many groups there are, which
/// is never more than twice as many as shapes.
pub const arrange = hot.function("solids.arrange", arrangeNow);

fn arrangeNow(list: []Solid, groups: []Group) usize {
    if (list.len == 0) return 0;
    var arranging: Arranging = .{ .list = list, .groups = groups, .count = 1 };
    arranging.divide(0, 0, list.len);
    return arranging.count;
}

const Arranging = struct {
    list: []Solid,
    groups: []Group,
    count: usize,

    /// A group with this few shapes is not divided any further.
    const few = 4;

    fn divide(self: *Arranging, group: usize, first: usize, count: usize) void {
        const shapes = self.list[first..][0..count];
        const low, const high = cornersOf(shapes);
        self.groups[group] = .{ .low = low, .high = high, .first = @intCast(first), .count = @intCast(count) };
        if (count <= few) return;

        halve(shapes, longestSide(high - low));
        const pair = self.count;
        self.count += 2;
        self.groups[group].first = @intCast(pair);
        self.groups[group].count = 0;
        self.divide(pair, first, count / 2);
        self.divide(pair + 1, first + count / 2, count - count / 2);
    }

    /// Brings the half that lies lower along an axis to the front, the way Hoare finds a median: only the side with the middle goes on.
    /// The border is never the last one, so that each side is smaller than both.
    fn halve(shapes: []Solid, axis: usize) void {
        var rest = shapes;
        var wanted = shapes.len / 2;
        while (rest.len > 1) {
            const border = placeOf(rest[(rest.len - 1) / 2], axis);
            var left: usize = 0;
            var right = rest.len - 1;
            while (true) {
                while (placeOf(rest[left], axis) < border) left += 1;
                while (placeOf(rest[right], axis) > border) right -= 1;
                if (left >= right) break;
                std.mem.swap(Solid, &rest[left], &rest[right]);
                left += 1;
                right -= 1;
            }
            if (wanted <= right) {
                rest = rest[0 .. right + 1];
            } else {
                rest = rest[right + 1 ..];
                wanted -= right + 1;
            }
        }
    }

    fn placeOf(shape: Solid, axis: usize) f32 {
        return shape.low[axis] + shape.high[axis];
    }
};

/// Groups that are still to be looked at. Each is half as large as the one before, so there are never many.
const Open = struct {
    list: [64]*const Group = undefined,
    count: usize = 0,

    fn from(groups: []const Group) Open {
        var open: Open = .{};
        if (groups.len > 0) open.add(&groups[0]);
        return open;
    }

    fn add(self: *Open, group: *const Group) void {
        self.list[self.count] = group;
        self.count += 1;
    }

    fn next(self: *Open) ?*const Group {
        if (self.count == 0) return null;
        self.count -= 1;
        return self.list[self.count];
    }
};

fn cornersOf(shapes: []const Solid) struct { V3, V3 } {
    var low: V3 = @splat(std.math.inf(f32));
    var high: V3 = @splat(-std.math.inf(f32));
    for (shapes) |shape| {
        low = @min(low, @as(V3, shape.low));
        high = @max(high, @as(V3, shape.high));
    }
    return .{ low, high };
}

fn longestSide(size: V3) usize {
    if (size[0] >= size[1] and size[0] >= size[2]) return 0;
    return if (size[1] >= size[2]) 1 else 2;
}

fn areApart(low: V3, high: V3, other_low: V3, other_high: V3) bool {
    return @reduce(.Or, low > other_high) or @reduce(.Or, high < other_low);
}

fn distanceTo(group: *const Group, from: V3, direction: V3) ?f32 {
    const low: V3 = group.low;
    const high: V3 = group.high;
    return physics.rayBox(from, direction, (low + high) * math.splat(0.5), high - low);
}
