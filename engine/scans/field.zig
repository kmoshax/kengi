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

        const line = try gpa.alloc(f32, @max(self.width, self.height));
        defer gpa.free(line);
        for (0..self.height) |y| blurLine(self.values[y * self.width ..], 1, line[0..self.width], weights);
        for (0..self.width) |x| blurLine(self.values[x..], self.width, line[0..self.height], weights);
    }

    /// Every pixel becomes the highest or the lowest of those in a square that goes so far to each side.
    pub fn spread(self: Field, gpa: std.mem.Allocator, reach: usize, which: enum { highest, lowest }) !void {
        const line = try gpa.alloc(f32, @max(self.width, self.height));
        defer gpa.free(line);
        const is_highest = which == .highest;
        for (0..self.height) |y| spreadLine(self.values[y * self.width ..], 1, line[0..self.width], reach, is_highest);
        for (0..self.width) |x| spreadLine(self.values[x..], self.width, line[0..self.height], reach, is_highest);
    }

    fn spreadLine(values: []f32, step: usize, line: []f32, reach: usize, is_highest: bool) void {
        for (line, 0..) |*to, i| to.* = values[i * step];
        for (0..line.len) |i| {
            var best = line[i];
            for (0..2 * reach + 1) |k| {
                const other = line[(i + line.len + k - @min(reach, line.len)) % line.len];
                best = if (is_highest) @max(best, other) else @min(best, other);
            }
            values[i * step] = best;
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

    fn blurLine(values: []f32, step: usize, line: []f32, weights: []const f32) void {
        for (line, 0..) |*to, i| to.* = values[i * step];
        const reach = weights.len - 1;
        for (0..line.len) |i| {
            var sum = line[i] * weights[0];
            for (weights[1..], 1..) |weight, away| {
                sum += weight * (line[(i + line.len * reach - away) % line.len] + line[(i + away) % line.len]);
            }
            values[i * step] = sum;
        }
    }
};
