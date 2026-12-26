const std = @import("std");

/// Pixels. A file that asks for more is wrong.
pub const largest_side = 8192;

pub const Size = struct { width: u32, height: u32 };

pub const Picture = struct {
    width: u32,
    height: u32,
    /// Red, green, blue and alpha, row by row from the top.
    pixels: [][4]u8,

    pub fn init(gpa: std.mem.Allocator, width: u32, height: u32) !Picture {
        return .{
            .width = width,
            .height = height,
            .pixels = try gpa.alloc([4]u8, @as(usize, width) * height),
        };
    }

    pub fn free(self: Picture, gpa: std.mem.Allocator) void {
        gpa.free(self.pixels);
    }

    /// The nearest pixel when x or y is past the edge.
    pub fn at(self: Picture, x: u32, y: u32) [4]u8 {
        const row: usize = @min(y, self.height - 1);
        return self.pixels[row * self.width + @min(x, self.width - 1)];
    }

    /// Colors count by how solid they are, so that clear edges do not turn dark.
    pub fn halved(self: Picture, gpa: std.mem.Allocator) !Picture {
        const half: Picture = try .init(gpa, @max(1, self.width / 2), @max(1, self.height / 2));

        for (0..half.height) |row| for (0..half.width) |column| {
            const x: u32 = @intCast(column * 2);
            const y: u32 = @intCast(row * 2);

            var color: @Vector(4, f32) = @splat(0);
            var solid: f32 = 0;
            for ([_][4]u8{ self.at(x, y), self.at(x + 1, y), self.at(x, y + 1), self.at(x + 1, y + 1) }) |pixel| {
                const weight = @as(f32, @floatFromInt(pixel[3])) + 0.01;
                color += @as(@Vector(4, f32), @floatFromInt(@as(@Vector(4, u8), pixel))) * @as(@Vector(4, f32), @splat(weight));
                solid += weight;
            }
            color /= @splat(solid);
            color[3] = solid / 4;

            half.pixels[row * half.width + column] = @as(@Vector(4, u8), @intFromFloat(color + @as(@Vector(4, f32), @splat(0.49))));
        };
        return half;
    }
};
