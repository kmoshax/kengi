const std = @import("std");
const V3 = @import("math.zig").V3;

/// One square of the ground, and where the ray above it comes and goes.
pub const Square = struct { x: i32, z: i32, enters: f32, leaves: f32 };

/// The squares that a ray passes over, one after the other. Square 0, 0 begins at x 0 and z 0.
pub const Squares = struct {
    at: [2]i32,
    step: [2]i32,
    /// How far along the ray the next border is, and how far apart borders are.
    border: [2]f32,
    between: [2]f32,
    far: f32,
    reach: f32,

    pub fn along(from: V3, direction: V3, begin: f32, reach: f32, size: f32) Squares {
        const start = from + direction * @as(V3, @splat(begin));
        var self: Squares = .{
            .at = .{ squareOf(start[0], size), squareOf(start[2], size) },
            .step = .{ 0, 0 },
            .border = @splat(std.math.inf(f32)),
            .between = @splat(std.math.inf(f32)),
            .far = begin,
            .reach = reach,
        };
        inline for (.{ 0, 2 }, 0..) |axis, i| {
            const way = direction[axis];
            if (@abs(way) > 1e-7) {
                const ahead = way > 0;
                const line = @as(f32, @floatFromInt(self.at[i] + @intFromBool(ahead))) * size;
                self.step[i] = if (ahead) 1 else -1;
                self.border[i] = (line - from[axis]) / way;
                self.between[i] = size / @abs(way);
            }
        }
        return self;
    }

    pub fn next(self: *Squares) ?Square {
        if (self.far >= self.reach) return null;
        const nearer: usize = if (self.border[0] < self.border[1]) 0 else 1;
        const square: Square = .{ .x = self.at[0], .z = self.at[1], .enters = self.far, .leaves = @min(self.border[nearer], self.reach) };

        self.far = self.border[nearer];
        self.border[nearer] += self.between[nearer];
        self.at[nearer] += self.step[nearer];
        return square;
    }
};

fn squareOf(place: f32, size: f32) i32 {
    return @intFromFloat(std.math.clamp(@floor(place / size), -1e6, 1e6));
}
