//! Cloth around a body: a point for each row and column. The columns close to a ring.
const std = @import("std");
const hot = @import("hot");
const bones = @import("../bones.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Holds = bones.Holds;
const Point = vectors.Point;
const V3 = vectors.V3;
const Way = @import("ways.zig").Way;
const all = vectors.all;
const cross = vectors.cross;
const float = vectors.float;

pub const Sheet = struct {
    way: Way,
    /// Where it begins, in metres along the way.
    from: f64,
    /// How long the side of a cell is.
    cell: f64,
    rows: usize,
    columns: usize,
    points: []const Point,
    normals: []const Point,
    holds: []const Holds,

    const Surface = struct { at: V3, normal: V3 };

    pub fn init(gpa: Allocator, way: Way, from: f64, cell: f64, columns: usize, points: []const Point, holds: []const Holds) !Sheet {
        const normals = try gpa.alloc(Point, points.len);
        const self: Sheet = .{
            .way = way,
            .from = from,
            .cell = cell,
            .rows = points.len / columns,
            .columns = columns,
            .points = points,
            .normals = normals,
            .holds = holds,
        };
        for (0..self.rows) |row| for (0..columns) |column| {
            normals[row * columns + column] = vectors.kept(self.acrossAt(row, column));
        };
        return self;
    }

    /// The same, with its points elsewhere.
    pub fn with(self: *const Sheet, gpa: Allocator, points: []const Point) !Sheet {
        return .init(gpa, self.way, self.from, self.cell, self.columns, points, self.holds);
    }

    fn acrossAt(self: *const Sheet, row: usize, column: usize) V3 {
        const r: i64 = @intCast(row);
        const c: i64 = @intCast(column);
        const down = self.point(self.at(r + 1, c)) - self.point(self.at(r - 1, c));
        const aside = self.point(self.at(r, c + 1)) - self.point(self.at(r, c - 1));
        const across = cross(down, aside);
        return if (vectors.length(across) > 1e-12) vectors.unit(across) else vectors.up;
    }

    /// Rows end at both ends, and columns go on around.
    pub fn at(self: *const Sheet, row: i64, column: i64) usize {
        const last: i64 = @intCast(self.rows - 1);
        const r: usize = @intCast(std.math.clamp(row, 0, last));
        const c: usize = @intCast(@mod(column, @as(i64, @intCast(self.columns))));
        return r * self.columns + c;
    }

    pub fn alongOf(self: *const Sheet, row: usize) f64 {
        return self.from + float(row) * self.cell;
    }

    pub fn point(self: *const Sheet, index: usize) V3 {
        return vectors.from(self.points[index]);
    }

    pub fn normal(self: *const Sheet, index: usize) V3 {
        return vectors.from(self.normals[index]);
    }

    /// Something between the points, by metres along the way and by the part of the way around.
    pub fn surfaceAt(self: *const Sheet, along: f64, around: f64) Surface {
        const between: Between = .init(self, along, around);
        return .{ .at = between.mixed(self.points), .normal = vectors.unit(between.mixed(self.normals)) };
    }

    pub fn holdsAt(self: *const Sheet, along: f64, around: f64) Holds {
        const between: Between = .init(self, along, around);
        var corners: [4]*const Holds = undefined;
        for (&corners, between.corners) |*corner, index| corner.* = &self.holds[index];
        return bones.mixed(&corners, &between.shares);
    }

    /// How long a ring of it is there.
    pub fn girthAt(self: *const Sheet, along: f64) f64 {
        const row: i64 = @intFromFloat(@round((along - self.from) / self.cell));
        var sum: f64 = 0;
        for (0..self.columns) |column| {
            const c: i64 = @intCast(column);
            sum += vectors.distance(self.point(self.at(row, c + 1)), self.point(self.at(row, c)));
        }
        return sum;
    }
};

/// The four points around a place on a sheet, and how much each counts there.
const Between = struct {
    corners: [4]usize,
    shares: [4]f64,

    fn init(sheet: *const Sheet, along: f64, around: f64) Between {
        const row = std.math.clamp((along - sheet.from) / sheet.cell, 0, float(sheet.rows) - 1.001);
        const column = around * float(sheet.columns);
        const down = row - @floor(row);
        const aside = column - @floor(column);
        const r: i64 = @intFromFloat(@floor(row));
        const c: i64 = @intFromFloat(@floor(column));
        return .{
            .corners = .{ sheet.at(r, c), sheet.at(r, c + 1), sheet.at(r + 1, c), sheet.at(r + 1, c + 1) },
            .shares = .{ (1 - down) * (1 - aside), (1 - down) * aside, down * (1 - aside), down * aside },
        };
    }

    fn mixed(self: *const Between, list: []const Point) V3 {
        var sum = all(0);
        for (self.corners, self.shares) |corner, share| sum += vectors.from(list[corner]) * all(share);
        return sum;
    }
};

/// Each point as the mean of itself and its neighbours, so many times. A point has as many numbers as fit.
pub fn blur(gpa: Allocator, points: anytype, columns: usize, times: usize) !void {
    const list: []f32 = @ptrCast(points);
    const width = @divExact(list.len, points.len);
    const rows = points.len / columns;
    const old = try gpa.alloc(f32, list.len);
    defer gpa.free(old);

    for (0..times) |_| {
        @memcpy(old, list);
        for (0..rows) |row| for (0..columns) |column| {
            const is_edge = row == 0 or row == rows - 1;
            const here = row * columns + column;
            const left = row * columns + (column + columns - 1) % columns;
            const right = row * columns + (column + 1) % columns;
            const above = if (is_edge) here else here - columns;
            const below = if (is_edge) here else here + columns;

            for (list[here * width ..][0..width], 0..) |*value, k| {
                const aside = double(old[left * width + k]) + old[right * width + k];
                const upright = double(old[above * width + k]) + old[below * width + k];
                value.* = @floatCast(double(old[here * width + k]) * 0.5 + (aside + upright) * 0.125);
            }
        };
    }
}

fn double(value: f32) f64 {
    return value;
}

/// What is stiff and lies on a sheet touches only its folds, and does not follow them.
pub const bridge = hot.function("tailor.sheet.bridge", bridgeNow);

fn bridgeNow(gpa: Allocator, sheet: *const Sheet, times: usize) Allocator.Error!Sheet {
    const points = try gpa.dupe(Point, sheet.points);
    try blur(gpa, points, sheet.columns, times);
    const smoothed = try sheet.with(gpa, points);

    const above = try gpa.alloc(f64, points.len);
    for (above, 0..) |*high, i| high.* = @max(0, vectors.dot(sheet.point(i) - smoothed.point(i), smoothed.normal(i)));

    const highest = try gpa.alloc(f32, points.len);
    for (0..sheet.rows) |row| for (0..sheet.columns) |column| {
        highest[row * sheet.columns + column] = @floatCast(highestAround(sheet, above, row, column));
    };
    try blur(gpa, highest, sheet.columns, 4);

    const lifted = try gpa.alloc(Point, points.len);
    for (lifted, highest, 0..) |*point, high, i| point.* = vectors.kept(smoothed.point(i) + smoothed.normal(i) * all(high));
    return sheet.with(gpa, lifted);
}

fn highestAround(sheet: *const Sheet, above: []const f64, row: usize, column: usize) f64 {
    const wide = 3;
    var most: f64 = 0;
    var down: i64 = -wide;
    while (down <= wide) : (down += 1) {
        var aside: i64 = -wide;
        while (aside <= wide) : (aside += 1) {
            most = @max(most, above[sheet.at(@as(i64, @intCast(row)) + down, @as(i64, @intCast(column)) + aside)]);
        }
    }
    return most;
}
