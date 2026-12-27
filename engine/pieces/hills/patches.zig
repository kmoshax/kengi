//! The ground is drawn in squares: the further away, the larger.
const std = @import("std");
const math = @import("math");
const hills = @import("hills");
const layout = hills.layout;
const drawing = @import("drawing");
const V3 = math.V3;
const splat = math.splat;

const points_across_smallest = layout.patch_cells * layout.smallest_cell / hills.apart;

const Heights = struct { low: f32, high: f32 };

/// How high every possible patch is, for each size. The next size has a quarter as many.
pub const Patches = struct {
    /// Along each side, of the smallest.
    count: usize,
    levels: []const []const Heights,

    pub fn init(gpa: std.mem.Allocator, world: hills.Hills, heights: []const f32) !Patches {
        const side: usize = @intCast(world.side);
        const count = side / points_across_smallest;
        const levels = try gpa.alloc([]const Heights, std.math.log2_int(usize, count) + 1);

        const smallest = try gpa.alloc(Heights, count * count);
        for (smallest, 0..) |*bounds, number| bounds.* = heightsIn(heights, side, number % count, number / count);
        levels[0] = smallest;
        for (levels[1..], 1..) |*level, number| level.* = try joined(gpa, levels[number - 1], count >> @intCast(number));
        return .{ .count = count, .levels = levels };
    }

    pub fn free(self: Patches, gpa: std.mem.Allocator) void {
        for (self.levels) |level| gpa.free(level);
        gpa.free(self.levels);
    }

    fn heightsIn(heights: []const f32, side: usize, x: usize, z: usize) Heights {
        var bounds: Heights = .{ .low = std.math.inf(f32), .high = -std.math.inf(f32) };
        // One more on each side, because the ground is smooth between the points.
        const across = points_across_smallest;
        for ((z * across) -| 1..@min(side, (z + 1) * across + 2)) |row| {
            for (heights[row * side ..][(x * across) -| 1..@min(side, (x + 1) * across + 2)]) |height| {
                bounds.low = @min(bounds.low, height);
                bounds.high = @max(bounds.high, height);
            }
        }
        return bounds;
    }

    fn joined(gpa: std.mem.Allocator, smaller: []const Heights, count: usize) ![]const Heights {
        const level = try gpa.alloc(Heights, count * count);
        for (level, 0..) |*bounds, number| {
            const corner = number / count * 2 * count * 2 + number % count * 2;
            const four = [_]Heights{ smaller[corner], smaller[corner + 1], smaller[corner + count * 2], smaller[corner + count * 2 + 1] };
            bounds.* = four[0];
            for (four[1..]) |other| bounds.* = .{ .low = @min(bounds.low, other.low), .high = @max(bounds.high, other.high) };
        }
        return level;
    }

    /// All of them around this eye.
    pub fn addTo(self: Patches, things: *drawing.Things, eye: V3, index_count: u32) !drawing.Things.Range {
        const first = things.count();
        const choice: Choice = .{ .patches = self, .things = things, .eye = eye, .index_count = index_count };
        try choice.look(self.levels.len - 1, 0, 0);
        return things.since(first, .solid);
    }
};

const Choice = struct {
    patches: Patches,
    things: *drawing.Things,
    eye: V3,
    index_count: u32,

    fn look(self: *const Choice, level: usize, x: usize, z: usize) !void {
        const bounds = self.patches.levels[level][z * (self.patches.count >> @intCast(level)) + x];
        const width = widthOf(level);
        const from_middle = @as(f32, @floatFromInt(self.patches.count)) * widthOf(0) / 2;
        const low: V3 = .{ @as(f32, @floatFromInt(x)) * width - from_middle, bounds.low, @as(f32, @floatFromInt(z)) * width - from_middle };
        const high: V3 = .{ low[0] + width, bounds.high, low[2] + width };

        const nearest = math.length(@max(low, @min(self.eye, high)) - self.eye);
        const is_small_enough = level == 0 or nearest >= widthOf(level - 1) * layout.reach_of_width;
        if (!is_small_enough) {
            for (0..4) |part| try self.look(level - 1, x * 2 + part % 2, z * 2 + part / 2);
            return;
        }

        const half = (high - low) * splat(0.5);
        const place: layout.Patch.Place = .{ .level = @intCast(level), .x = @intCast(x), .z = @intCast(z) };
        try self.things.add(&.{.{
            .middle = low + half,
            .radius = math.length(half),
            .coarsest = std.math.inf(f32),
            .first = 0,
            .count = self.index_count,
            .number = @bitCast(place),
        }});
    }
};

fn widthOf(level: usize) f32 {
    return @floatFromInt(@as(usize, layout.patch_cells * layout.smallest_cell) << @intCast(level));
}
