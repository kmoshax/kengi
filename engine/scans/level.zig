//! A picture on its way to the GPU: 16 bits for each number, so that nothing is lost while it gets smaller and smaller.
const std = @import("std");
const Picture = @import("images").Picture;

pub const Pixel = @Vector(4, u16);
pub const most = std.math.maxInt(u16);

pub const Level = struct {
    width: u32,
    height: u32,
    pixels: []Pixel,

    pub fn init(gpa: std.mem.Allocator, width: u32, height: u32) !Level {
        return .{ .width = width, .height = height, .pixels = try gpa.alloc(Pixel, @as(usize, width) * height) };
    }

    pub fn free(self: Level, gpa: std.mem.Allocator) void {
        gpa.free(self.pixels);
    }

    pub fn row(self: Level, y: usize) []Pixel {
        return self.pixels[y * self.width ..][0..self.width];
    }

    /// Half as wide and high. With `by_cover` pixels count by how much the last number says that they are there.
    pub fn halved(self: Level, gpa: std.mem.Allocator, by_cover: bool) !Level {
        const half: Level = try .init(gpa, @max(1, self.width / 2), @max(1, self.height / 2));
        for (0..half.height) |y| {
            const first = self.row(@min(y * 2, self.height - 1));
            const second = self.row(@min(y * 2 + 1, self.height - 1));
            for (half.row(y), 0..) |*pixel, x| {
                const left = @min(x * 2, self.width - 1);
                const right = @min(x * 2 + 1, self.width - 1);
                const four = [4]Pixel{ first[left], first[right], second[left], second[right] };
                pixel.* = if (by_cover) middleByCover(four) else middle(four);
            }
        }
        return half;
    }

    fn middle(four: [4]Pixel) Pixel {
        var sum: @Vector(4, u32) = @splat(2);
        for (four) |pixel| sum += pixel;
        return @intCast(sum / @as(@Vector(4, u32), @splat(4)));
    }

    fn middleByCover(four: [4]Pixel) Pixel {
        var sum: @Vector(4, u64) = @splat(0);
        var cover: u64 = 0;
        for (four) |pixel| {
            // Where nothing is there at all, the colours still have to be some.
            const weight = @as(u64, pixel[3]) + 1;
            sum += @as(@Vector(4, u64), pixel) * @as(@Vector(4, u64), @splat(weight));
            cover += pixel[3];
        }
        var result: Pixel = @intCast(sum / @as(@Vector(4, u64), @splat(cover + 4)));
        result[3] = @intCast(cover / 4);
        return result;
    }

    pub fn average(self: Level) [4]f32 {
        var sum: @Vector(4, f64) = @splat(0);
        for (self.pixels) |pixel| sum += @floatFromInt(pixel);
        const mean = sum / @as(@Vector(4, f64), @splat(@as(f64, most) * @as(f64, @floatFromInt(self.pixels.len))));
        return @as(@Vector(4, f32), @floatCast(mean));
    }

    /// With 8 bits, after `change` had a look at every pixel.
    pub fn picture(self: Level, gpa: std.mem.Allocator, context: anytype, comptime change: fn (@TypeOf(context), Pixel, usize) [4]u8) !Picture {
        const out: Picture = try .init(gpa, self.width, self.height);
        for (self.pixels, out.pixels, 0..) |pixel, *shown, i| shown.* = change(context, pixel, i);
        return out;
    }
};
