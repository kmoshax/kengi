//! One number for each pixel of a picture that repeats: what leaves it on one side comes in on the other.
const std = @import("std");
const Picture = @import("images").Picture;

pub const Field = struct {
    width: u32,
    height: u32,
    values: []f32,

    pub fn init(gpa: std.mem.Allocator, width: u32, height: u32) !Field {
        return .{ .width = width, .height = height, .values = try gpa.alloc(f32, @as(usize, width) * height) };
    }

    /// White is 1.
    pub fn ofPicture(gpa: std.mem.Allocator, picture: Picture) !Field {
        const field: Field = try .init(gpa, picture.width, picture.height);
        for (field.values, picture.pixels) |*value, pixel| value.* = @as(f32, @floatFromInt(pixel[0])) / 255;
        return field;
    }

    pub fn free(self: Field, gpa: std.mem.Allocator) void {
        gpa.free(self.values);
    }

    pub fn row(self: Field, y: usize) []f32 {
        return self.values[y * self.width ..][0..self.width];
    }

    /// Left, right, above and below.
    pub fn around(self: Field, i: u32) [4]u32 {
        const x = i % self.width;
        const y = i / self.width;
        return .{
            y * self.width + (x + self.width - 1) % self.width,
            y * self.width + (x + 1) % self.width,
            (y + self.height - 1) % self.height * self.width + x,
            (y + 1) % self.height * self.width + x,
        };
    }

    /// Every pixel becomes the middle of those around it, which count less the farther they are. `wide` is in pixels.
    pub fn blur(self: Field, gpa: std.mem.Allocator, wide: f32) !void {
        const reach: usize = @intFromFloat(@ceil(wide * 3));
        const weights = try gpa.alloc(f32, reach + 1);
        defer gpa.free(weights);
        var sum: f32 = 0;
        for (weights, 0..) |*weight, away| {
            const share = @as(f32, @floatFromInt(away)) / wide;
            weight.* = @exp(-0.5 * share * share);
            sum += if (away == 0) weight.* else 2 * weight.*;
        }
        for (weights) |*weight| weight.* /= sum;

        try self.join(gpa, reach, Middle{ .weights = weights });
    }

    /// Every pixel becomes the highest or the lowest of those in a square that goes so far to each side.
    pub fn spread(self: Field, gpa: std.mem.Allocator, reach: usize, comptime which: enum { highest, lowest }) !void {
        try self.join(gpa, reach, if (which == .highest) Highest{} else Lowest{});
    }

    /// Joins every pixel with those beside it, and then with those above and below it, up to `reach` pixels away. Whole rows are
    /// joined with whole rows, because a processor does that eight numbers at a time.
    fn join(self: Field, gpa: std.mem.Allocator, reach: usize, way: anytype) !void {
        const longer = try gpa.alloc(f32, self.width + 2 * reach);
        defer gpa.free(longer);
        for (0..self.height) |y| {
            const pixels = self.row(y);
            for (longer, 0..) |*to, i| to.* = pixels[(i + reach * (self.width - 1)) % self.width];
            way.begin(pixels, longer[reach..][0..self.width]);
            for (1..reach + 1) |away| way.add(pixels, longer[reach - away ..][0..self.width], longer[reach + away ..][0..self.width], away);
        }

        const before: Field = try .init(gpa, self.width, self.height);
        defer before.free(gpa);
        @memcpy(before.values, self.values);
        for (0..self.height) |y| {
            const pixels = self.row(y);
            way.begin(pixels, before.row(y));
            for (1..reach + 1) |away| {
                const above = before.row((y + away * (self.height - 1)) % self.height);
                const below = before.row((y + away) % self.height);
                way.add(pixels, above, below, away);
            }
        }
    }

    /// Where fewer than `small` pixels beside each other have this value, 0 or 1, they get the other one.
    pub fn withoutIslands(self: Field, gpa: std.mem.Allocator, value: f32, small: usize) !void {
        const seen = try gpa.alloc(bool, self.values.len);
        defer gpa.free(seen);
        @memset(seen, false);
        var island: std.ArrayList(u32) = .empty;
        defer island.deinit(gpa);

        for (0..self.values.len) |start| {
            if (seen[start] or self.values[start] != value) continue;
            island.clearRetainingCapacity();
            try island.append(gpa, @intCast(start));
            seen[start] = true;
            var next: usize = 0;
            while (next < island.items.len) : (next += 1) {
                for (self.around(island.items[next])) |beside| {
                    if (seen[beside] or self.values[beside] != value) continue;
                    seen[beside] = true;
                    try island.append(gpa, beside);
                }
            }
            if (island.items.len < small) for (island.items) |i| {
                self.values[i] = 1 - value;
            };
        }
    }
};

const Middle = struct {
    weights: []const f32,

    fn begin(self: Middle, sums: []f32, own: []const f32) void {
        for (sums, own) |*sum, value| sum.* = value * self.weights[0];
    }

    fn add(self: Middle, sums: []f32, before: []const f32, after: []const f32, away: usize) void {
        const weight = self.weights[away];
        for (sums, before, after) |*sum, one, other| sum.* += weight * (one + other);
    }
};

const Highest = struct {
    fn begin(_: Highest, best: []f32, own: []const f32) void {
        @memcpy(best, own);
    }

    fn add(_: Highest, best: []f32, before: []const f32, after: []const f32, _: usize) void {
        for (best, before, after) |*value, one, other| value.* = @max(value.*, one, other);
    }
};

const Lowest = struct {
    fn begin(_: Lowest, best: []f32, own: []const f32) void {
        @memcpy(best, own);
    }

    fn add(_: Lowest, best: []f32, before: []const f32, after: []const f32, _: usize) void {
        for (best, before, after) |*value, one, other| value.* = @min(value.*, one, other);
    }
};
