//! Cloth that is cut a little too large, as clothes are, hangs until it rests. Its folds come from that. It hangs as Macklin and others do
//! it ("Small Steps in Physics Simulation", 2019).
const std = @import("std");
const hot = @import("hot");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Dice = @import("../dice.zig").Dice;
const Point = vectors.Point;
const Sheet = @import("sheet.zig").Sheet;
const V3 = vectors.V3;
const all = vectors.all;
const dot = vectors.dot;
const from = vectors.from;
const kept = vectors.kept;
const margin = @import("laying.zig").margin;

const steps_per_second = 600;
const gravity = 9.8;

pub const Cut = struct {
    /// How far it is from what is under it, at least.
    gap: f64,
    /// How hard it is to bend, from 0 to 1.
    stiff: f64,
    /// How much it is pulled down, from 0 to 1.
    falls: f64,
    /// How long it hangs.
    seconds: f64,
    rows: []const Row,
    /// Which points are sewn on and do not move.
    is_sewn: []const bool,
    /// How far out each point is before it hangs. By chance where it is not said.
    folds: []const ?f64,

    pub const Row = struct {
        /// How many times as much cloth there is as what it lies on needs, around and along.
        around: f64,
        along: f64,
        /// So far above the skin something holds it down, such as a belt or a cuff.
        tied: ?f64,
    };
};

/// `base` is what it lies on, as it was laid.
pub const hang = hot.function("tailor.hanging.hang", hangNow);

fn hangNow(gpa: Allocator, base: *const Sheet, cut: *const Cut) Allocator.Error!Sheet {
    const columns = base.columns;
    const first = margin * columns;
    const count = cut.rows.len * columns;

    const points = try gpa.alloc(Point, count);
    var dice: Dice = .{ .state = 7 };
    for (points, first..) |*point, i| {
        const by_chance = if (cut.seconds > 0) 0.004 * dice.roll() else 0;
        const lift = cut.folds[i - first] orelse by_chance;
        point.* = kept(base.point(i) + base.normal(i) * all(cut.gap + lift));
    }

    var hanging: Hanging = try .init(gpa, points, base, cut);
    try hanging.sew(gpa);
    hanging.hang();
    return .init(gpa, base.way, base.alongOf(margin), base.cell, columns, points, base.holds[first..][0..count]);
}

const Hanging = struct {
    base: *const Sheet,
    cut: *const Cut,
    points: []Point,
    before: []Point,
    speeds: []Point,
    ground: []Ground,
    links: []const Link = &.{},

    /// What a point must stay above: a place, and the way out of it.
    const Ground = struct { at: Point, normal: Point };
    /// Two points that want to be so far apart. The softer it is, the less they care.
    const Link = struct { a: u32, b: u32, long: f32, soft: f32 };

    fn init(gpa: Allocator, points: []Point, base: *const Sheet, cut: *const Cut) !Hanging {
        const speeds = try gpa.alloc(Point, points.len);
        @memset(speeds, @splat(0));
        return .{
            .base = base,
            .cut = cut,
            .points = points,
            .before = try gpa.dupe(Point, points),
            .speeds = speeds,
            .ground = try gpa.alloc(Ground, points.len),
        };
    }

    fn hang(self: *Hanging) void {
        const count: usize = @intFromFloat(@round(self.cut.seconds * steps_per_second));
        for (0..count) |step| {
            const is_late = step * 10 > count * 7;
            if (step % 12 == 0) self.findGround();
            self.fall();
            self.pull();
            self.stayOutside();
            self.settle(if (is_late) 0.97 else 0.995);
        }
    }

    /// How much a point moves. One that is sewn on does not.
    fn moves(self: *const Hanging, point: usize) f64 {
        return if (self.cut.is_sewn[point]) 0 else 1;
    }

    fn sew(self: *Hanging, gpa: Allocator) !void {
        const columns = self.base.columns;
        const bends = 60 * (1 - self.cut.stiff) * (1 - self.cut.stiff) + 1;
        const slants = 1.5;

        var links: std.ArrayList(Link) = .empty;
        for (self.cut.rows, 0..) |cut, row| for (0..columns) |column| {
            const start = row * columns;
            const here = start + column;
            const right = start + (column + 1) % columns;
            const further = start + (column + 2) % columns;
            const wide = self.apart(here, right) * cut.around;
            try links.append(gpa, link(here, right, wide, 0));
            try links.append(gpa, link(here, further, self.apart(here, further) * cut.around, bends));

            if (row + 1 < self.cut.rows.len) {
                const high = self.apart(here, here + columns) * cut.along;
                const slant = @sqrt(wide * wide + high * high);
                try links.append(gpa, link(here, here + columns, high, 0));
                try links.append(gpa, link(here, right + columns, slant, slants));
                try links.append(gpa, link(right, here + columns, slant, slants));
            }
            if (row + 2 < self.cut.rows.len) {
                try links.append(gpa, link(here, here + 2 * columns, self.apart(here, here + 2 * columns) * cut.along, bends));
            }
        };

        // In a mixed order no side is pulled first.
        var dice: Dice = .{ .state = 3 };
        dice.shuffle(Link, links.items);
        self.links = links.items;
    }

    fn apart(self: *const Hanging, a: usize, b: usize) f64 {
        return vectors.distance(from(self.points[a]), from(self.points[b]));
    }

    fn link(a: usize, b: usize, long: f64, soft: f64) Link {
        return .{ .a = @intCast(a), .b = @intCast(b), .long = @floatCast(long), .soft = @floatCast(soft) };
    }

    fn fall(self: *Hanging) void {
        const time = 1.0 / @as(f64, steps_per_second);
        for (self.points, self.before, self.speeds, 0..) |*point, *before, *speed, i| {
            const moving = self.moves(i);
            speed[1] = @floatCast(speed[1] - gravity * self.cut.falls * time * moving);
            before.* = point.*;
            point.* = kept(from(point.*) + from(speed.*) * all(time) * all(moving));
        }
    }

    fn pull(self: *Hanging) void {
        for (self.links) |one| {
            const first = self.moves(one.a);
            const second = self.moves(one.b);
            if (first + second == 0) continue;

            const a = from(self.points[one.a]);
            const b = from(self.points[one.b]);
            const way = b - a;
            const far = vectors.length(way) + 1e-9;
            const by = way * all((far - one.long) / far / (first + second + one.soft));
            self.points[one.a] = kept(a + by * all(first));
            self.points[one.b] = kept(b - by * all(second));
        }
    }

    fn findGround(self: *Hanging) void {
        for (self.ground, self.points) |*ground, point| {
            const spot = self.base.way.spot(from(point));
            const under = self.base.surfaceAt(spot.along, spot.around);
            ground.* = .{ .at = kept(under.at), .normal = kept(under.normal) };
        }
    }

    fn stayOutside(self: *Hanging) void {
        for (self.points, self.before, self.ground, 0..) |*point, before, ground, i| {
            if (self.cut.is_sewn[i]) continue;
            const tied = self.cut.rows[i / self.base.columns].tied;
            const normal = from(ground.normal);
            const high = dot(from(point.*) - from(ground.at), normal);
            const goal = if (high < self.cut.gap) self.cut.gap else @min(high, tied orelse high);
            if (goal == high) continue;

            // It sticks a little to what it lies on.
            const rubs: f64 = if (tied == null) 0.4 else 0.9;
            const lifted = from(kept(from(point.*) + normal * all(goal - high)));
            const moved = lifted - from(before);
            const aside = moved - normal * all(dot(moved, normal));
            point.* = kept(lifted - aside * all(rubs));
        }
    }

    fn settle(self: *Hanging, keeps: f64) void {
        for (self.speeds, self.points, self.before) |*speed, point, before| {
            speed.* = kept((from(point) - from(before)) * all(steps_per_second) * all(keeps));
        }
    }
};
