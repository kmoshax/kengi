const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const V2 = math.V2;

const side: usize = layout.reach_side;
const spacing = layout.reach_spacing;
const half: f32 = @as(f32, side) * 0.5;

/// How much of the waves arrives at each place: nothing behind an island, and all of it far out. Beyond the grid it is as at its edge.
pub const Reach = extern struct {
    /// Row after row.
    parts: [side * side]u8,

    pub const everywhere: Reach = .{ .parts = @splat(255) };

    /// The middle of one place of the grid, in metres.
    pub fn place(column: usize, row: usize) V2 {
        return .{ fromMiddle(column), fromMiddle(row) };
    }

    fn fromMiddle(number: usize) f32 {
        return (@as(f32, @floatFromInt(number)) + 0.5 - half) * spacing;
    }

    pub fn set(self: *Reach, column: usize, row: usize, share: f32) void {
        self.parts[row * side + column] = @intFromFloat(@round(math.clamp(share, 0, 1) * 255));
    }

    /// The shader does the same in surface.slang.
    pub fn at(self: *const Reach, wanted: V2) f32 {
        const last: V2 = @splat(side - 1);
        const in_grid = @min(@max(wanted / @as(V2, @splat(spacing)) + @as(V2, @splat(half - 0.5)), @as(V2, @splat(0))), last);
        const first = @floor(in_grid);
        const between = in_grid - first;
        const column: usize = @intFromFloat(first[0]);
        const row: usize = @intFromFloat(first[1]);

        const near = std.math.lerp(self.get(column, row), self.get(column + 1, row), between[0]);
        const far = std.math.lerp(self.get(column, row + 1), self.get(column + 1, row + 1), between[0]);
        return std.math.lerp(near, far, between[1]) / 255;
    }

    fn get(self: *const Reach, column: usize, row: usize) f32 {
        return @floatFromInt(self.parts[@min(row, side - 1) * side + @min(column, side - 1)]);
    }
};
