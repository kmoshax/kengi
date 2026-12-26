//! The sides of a rock, for whoever walks against it and for every ray that meets it. stones.slang draws the same ones, with rounded edges.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const layout = @import("layout.zig");
const uneven = @import("places.zig").uneven;
const V3 = math.V3;
const splat = math.splat;

pub const Rock = struct {
    middle: V3,
    /// From the middle to where its ball ends.
    reach: V3,
    square: [2]i32,

    pub fn init(stone: *const layout.Stone, size: f32, foot: V3, square: [2]i32) Rock {
        const wide = stone.width * size / 2;
        const tall = stone.height * size;
        return .{
            .middle = foot + V3{ 0, tall * layout.stone_sunk, 0 },
            .reach = .{ wide, tall * (1 - layout.stone_sunk), wide },
            .square = square,
        };
    }

    pub fn low(self: Rock) V3 {
        return self.middle - self.reach;
    }

    pub fn high(self: Rock) V3 {
        return self.middle + self.reach;
    }

    pub fn planes(self: Rock) [layout.stone_sides]physics.Plane {
        var all: [layout.stone_sides]physics.Plane = undefined;
        for (&all, 0..) |*plane, number| {
            const way, const far = sideOf(self.square, @intCast(number));
            const slope = way / self.reach;
            const normal = math.normalize(slope);
            plane.* = .{ .normal = normal, .far = math.dot(normal, self.middle) + far / @sqrt(math.dot(slope, slope)) };
        }
        return all;
    }
};

/// `brokenSide` in stones.slang does the same.
fn sideOf(square: [2]i32, number: u32) struct { V3, f32 } {
    const own = uneven(.{ @bitCast(square[0]), @bitCast(square[1]), 100 + number });
    const counted: f32 = @floatFromInt(number);
    const up = 1 - (2 * counted + 1) / @as(f32, layout.stone_sides);
    const turn = counted * 2.39996 + own[1] * 6.283 / @as(f32, layout.stone_sides);
    const aside = @sqrt(1 - up * up);
    const way: V3 = .{ @cos(turn) * aside, up, @sin(turn) * aside };
    return .{ math.normalize(way + (own - splat(0.5)) * splat(0.9)), std.math.lerp(0.45, 0.95, own[2]) };
}
