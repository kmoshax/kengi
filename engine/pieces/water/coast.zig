//! What the shore does to waves that come from the open sea: they turn toward it, get slower and higher, and break.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const Point = layout.CoastPoint;
const V2 = math.V2;

const side: usize = layout.coast_side;
const half: f32 = @as(f32, side) / 2;
const finest = 2;
const coarsest = 16;

/// Deeper than this the ground does nothing to the waves that reach a beach.
const deepest = layout.breakers_from;
const gravity = 9.81;

/// Known for points on a square grid around the middle of the world. Beyond it there is open sea.
pub const Coast = extern struct {
    /// Metres from one point to the next.
    spacing: f32,
    /// Row after row.
    points: [side * side]Point,

    /// How high the ground is, asked at x and z.
    pub const Ground = *const fn (x: f64, z: f64) f64;

    /// What waves come from outside: how the wind blows, and seconds from one to the next.
    pub const Swell = struct { wind: V2, period: f32 };

    pub fn make(self: *Coast, level: f32, ground: Ground, swell: Swell) void {
        self.spacing = finest;
        while (self.spacing < coarsest and hasShallowsOutside(self.spacing, level, ground)) self.spacing *= 2;

        self.measure(level, ground);
        self.sendIn(swell);
        while (self.sweep(swell)) {}
        self.finish(swell);
    }

    pub fn isOver(self: *const Coast, level: f32, ground: Ground) bool {
        const every = 1021;
        var index: usize = 0;
        while (index < self.points.len) : (index += every) {
            const place = self.placeOf(index % side, index / side);
            if (self.points[index].depth != depthAt(place, level, ground)) return false;
        }
        return true;
    }

    fn depthAt(place: V2, level: f32, ground: Ground) f32 {
        return level - @as(f32, @floatCast(ground(place[0], place[1])));
    }

    /// Whether the grid would leave out some of the shore. Looks as far as the next larger one would reach.
    fn hasShallowsOutside(spacing: f32, level: f32, ground: Ground) bool {
        const looks = 128;
        const apart = spacing * 2 * @as(f32, side) / looks;
        for (0..looks) |row| for (0..looks) |column| {
            const place = (V2{ @floatFromInt(column), @floatFromInt(row) } - @as(V2, @splat(looks / 2))) * @as(V2, @splat(apart));
            const is_inside = @reduce(.And, @abs(place) < @as(V2, @splat(half * spacing)));
            if (!is_inside and depthAt(place, level, ground) < deepest) return true;
        };
        return false;
    }

    fn placeOf(self: *const Coast, column: usize, row: usize) V2 {
        return (V2{ @floatFromInt(column), @floatFromInt(row) } - @as(V2, @splat(half))) * @as(V2, @splat(self.spacing));
    }

    fn measure(self: *Coast, level: f32, ground: Ground) void {
        const most_threads = 8;
        const count = std.math.clamp(std.Thread.getCpuCount() catch 1, 1, most_threads);
        var threads: [most_threads]?std.Thread = @splat(null);
        for (threads[0..count], 0..) |*thread, first| {
            thread.* = std.Thread.spawn(.{}, measureRows, .{ self, level, ground, first, count }) catch null;
            if (thread.* == null) self.measureRows(level, ground, first, count);
        }
        for (threads) |thread| if (thread) |running| running.join();
    }

    fn measureRows(self: *Coast, level: f32, ground: Ground, first: usize, every: usize) void {
        var row = first;
        while (row < side) : (row += every) {
            for (self.points[row * side ..][0..side], 0..) |*point, column| {
                const place = self.placeOf(column, row);
                point.* = .{
                    .depth = depthAt(place, level, ground),
                    .arrival = std.math.inf(f32),
                    .share = 0,
                    .chance = chanceOf(place),
                };
            }
        }
    }

    /// So that a wave runs farther up the beach here than a few steps away.
    fn chanceOf(place: V2) f32 {
        const wide = math.noise(.{ place[0] / 27, 0.5, place[1] / 27 });
        const narrow = math.noise(.{ place[0] / 8, 9.5, place[1] / 8 });
        return wide + narrow * 0.3;
    }

    /// Around the edge the waves are still as straight as far out.
    fn sendIn(self: *Coast, swell: Swell) void {
        const wave = swell.period * speedOver(1000, swell.period);
        for (0..side) |row| for (0..side) |column| {
            const is_edge = row == 0 or column == 0 or row == side - 1 or column == side - 1;
            if (!is_edge) continue;
            const point = &self.points[row * side + column];
            point.arrival = math.dot(self.placeOf(column, row), swell.wind) / wave;
            point.share = 1;
        };
    }

    /// Waves get slower where they feel the ground (Eckart). On the beach they run on by themselves.
    fn speedOver(depth: f32, period: f32) f32 {
        const pace = std.math.tau / period;
        const on_beach = 0.35;
        return gravity / pace * @sqrt(std.math.tanh(pace * pace * @max(depth, on_beach) / gravity));
    }

    /// Every point is reached by the wave that is there first (Zhang, Zhao and Qian, "High order fast sweeping methods for static
    /// Hamilton-Jacobi equations", 2004, equation 2.3). Gives whether an earlier one was found anywhere.
    fn sweep(self: *Coast, swell: Swell) bool {
        var has_changed = false;
        for ([_]bool{ false, true }) |upward| for ([_]bool{ false, true }) |leftward| {
            for (1..side - 1) |row_step| for (1..side - 1) |column_step| {
                const row = if (upward) side - 1 - row_step else row_step;
                const column = if (leftward) side - 1 - column_step else column_step;
                if (self.reach(row * side + column, swell)) has_changed = true;
            };
        };
        return has_changed;
    }

    fn reach(self: *Coast, index: usize, swell: Swell) bool {
        const points = &self.points;
        const point = &points[index];
        const across = earlier(points[index - 1], points[index + 1]);
        const along = earlier(points[index - side], points[index + side]);
        const step = self.spacing / (speedOver(point.depth, swell.period) * swell.period);
        const apart = across.arrival - along.arrival;

        var new = if (apart < 0) across else along;
        if (@abs(apart) < step) {
            const both = (across.arrival + along.arrival + @sqrt(2 * step * step - apart * apart)) / 2;
            const of_across = both - across.arrival;
            const of_along = both - along.arrival;
            new.share = (across.share * of_across + along.share * of_along) / (of_across + of_along);
            new.arrival = both;
        } else new.arrival += step;

        const much_earlier = 1e-4;
        if (!(new.arrival < point.arrival - much_earlier)) return false;
        point.arrival = new.arrival;
        point.share = new.share * overLand(point.depth, self.spacing);
        return true;
    }

    fn earlier(a: Point, b: Point) Point {
        return if (a.arrival < b.arrival) a else b;
    }

    /// Hardly anything of a wave gets over land that is higher than itself.
    fn overLand(depth: f32, distance: f32) f32 {
        const too_high = 0.3;
        return @exp(-math.clamp(-depth - too_high, 0, 1) * distance);
    }

    /// Waves lose height when they turn around something, and no front is quite straight.
    fn finish(self: *Coast, swell: Swell) void {
        for (1..side - 1) |row| for (1..side - 1) |column| {
            const index = row * side + column;
            const way: V2 = .{
                self.points[index + 1].arrival - self.points[index - 1].arrival,
                self.points[index + side].arrival - self.points[index - side].arrival,
            };
            const straight = math.dot(way, swell.wind) / @max(math.length(way), 1e-6);
            const turned = math.clamp((straight + 0.4) / 1.2, 0, 1);
            self.points[index].share *= std.math.lerp(0.35, 1, turned * turned * (3 - 2 * turned));
        };
        for (0..side) |row| for (0..side) |column| {
            const place = self.placeOf(column, row);
            const wide = math.noise(.{ place[0] / 38, 3.5, place[1] / 38 }) - 0.5;
            const small = math.noise(.{ place[0] / 9, 7.5, place[1] / 9 }) - 0.5;
            self.points[row * side + column].arrival += wide * 0.5 + small * 0.1;
        };
    }

    /// The coast at one place, and which way the waves run there.
    pub const Here = struct { point: Point, onward: V2 };

    /// Smooth between the points, with a cubic B-spline. coast.slang does the same.
    pub fn at(self: *const Coast, place: V2) Here {
        const last: V2 = @splat(side - 1);
        const in_grid = @min(@max(place / @as(V2, @splat(self.spacing)) + @as(V2, @splat(half)), @as(V2, @splat(0))), last);
        const first = @floor(in_grid);
        const across = sharesOf(in_grid[0] - first[0]);
        const along = sharesOf(in_grid[1] - first[1]);

        const Four = @Vector(4, f32);
        var sum: Four = @splat(0);
        var onward: V2 = @splat(0);
        for (0..4) |row| for (0..4) |column| {
            const x = clampedStep(first[0], column);
            const z = clampedStep(first[1], row);
            const point = self.points[z * side + x];
            sum += Four{ point.depth, point.arrival, point.share, point.chance } * @as(Four, @splat(across.height[column] * along.height[row]));
            onward += @as(V2, @splat(point.arrival)) * V2{ across.slope[column] * along.height[row], across.height[column] * along.slope[row] };
        };
        const beyond = self.beyondEdge(place);
        const depth = std.math.lerp(sum[0], layout.open_sea_depth, beyond);
        const share = std.math.lerp(sum[2], 1, beyond);
        return .{ .point = .{ .depth = depth, .arrival = sum[1], .share = share, .chance = sum[3] }, .onward = onward / @as(V2, @splat(self.spacing)) };
    }

    /// How much of the open sea is at a place, from 0 on the grid to 1 beyond it.
    fn beyondEdge(self: *const Coast, place: V2) f32 {
        const to_edge = @as(V2, @splat(self.spacing * (half - 1))) - @abs(place);
        return 1 - math.clamp(@reduce(.Min, to_edge) / (layout.coast_fades * self.spacing), 0, 1);
    }

    fn clampedStep(first: f32, step: usize) usize {
        const index = @as(i32, @intFromFloat(first)) - 1 + @as(i32, @intCast(step));
        return @intCast(std.math.clamp(index, 0, @as(i32, side - 1)));
    }

    const Shares = struct { height: [4]f32, slope: [4]f32 };

    fn sharesOf(part: f32) Shares {
        const rest = 1 - part;
        const square = part * part;
        const cube = square * part;
        return .{
            .height = .{ rest * rest * rest / 6, (4 - 6 * square + 3 * cube) / 6, (1 + 3 * part + 3 * square - 3 * cube) / 6, cube / 6 },
            .slope = .{ -rest * rest / 2, (3 * square - 4 * part) / 2, (1 + 2 * part - 3 * square) / 2, square / 2 },
        };
    }
};
