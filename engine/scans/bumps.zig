//! Which way a scan looks at each pixel, how rough it is, and how open to the sky or, for a sheet of leaves, how much light comes
//! through.
const std = @import("std");
const images = @import("images");
const Level = @import("level.zig").Level;
const Pixel = @import("level.zig").Pixel;
const most = @import("level.zig").most;
const Pictures = @import("making.zig").Pictures;
const Field = @import("field.zig").Field;

const V3 = @Vector(3, f32);

pub const Bumps = struct {
    /// Writes all sizes of the first picture into `out`, and then those of the second.
    pub fn pack(gpa: std.mem.Allocator, pictures: *const Pictures, out: []u8) !void {
        var ways = try firstWays(gpa, pictures);
        defer ways.free(gpa);
        var rests = try firstRests(gpa, pictures);
        defer rests.free(gpa);

        var way_bytes = out[0 .. out.len / 2];
        var rest_bytes = out[out.len / 2 ..];
        while (true) {
            const size = images.packedSize(ways.width, ways.height);
            const shown_ways = try ways.picture(gpa, {}, wayShown);
            defer shown_ways.free(gpa);
            images.bc5.pack(shown_ways, way_bytes[0..size]);
            const shown_rests = try rests.picture(gpa, ways, restShown);
            defer shown_rests.free(gpa);
            images.bc5.pack(shown_rests, rest_bytes[0..size]);

            way_bytes = way_bytes[size..];
            rest_bytes = rest_bytes[size..];
            if (way_bytes.len == 0) return;
            try shrink(gpa, &ways);
            try shrink(gpa, &rests);
        }
    }

    /// Only which way it looks, for something that lies on a flat picture. Heights are in pixels.
    pub fn packHeights(gpa: std.mem.Allocator, heights: Field, out: []u8) !void {
        var ways = try waysOfHeights(gpa, heights);
        defer ways.free(gpa);
        var rest = out;
        while (true) {
            const size = images.packedSize(ways.width, ways.height);
            const shown = try ways.picture(gpa, {}, wayShown);
            defer shown.free(gpa);
            images.bc5.pack(shown, rest[0..size]);
            rest = rest[size..];
            if (rest.len == 0) return;
            try shrink(gpa, &ways);
        }
    }

    fn shrink(gpa: std.mem.Allocator, level: *Level) !void {
        const smaller = try level.halved(gpa, false);
        level.free(gpa);
        level.* = smaller;
    }
};

/// Its first three numbers are a direction with length 1. In smaller sizes the length tells how much the directions differed.
fn firstWays(gpa: std.mem.Allocator, pictures: *const Pictures) !Level {
    const color = pictures.get(.color).?;
    const level: Level = try .init(gpa, color.width, color.height);
    const normal = pictures.get(.normal) orelse {
        @memset(level.pixels, stored(.{ 0, 0, 1 }));
        return level;
    };
    for (normal.pixels, level.pixels) |from, *to| {
        const x = (@as(f32, @floatFromInt(from[0])) - 128) / 127;
        const y = (@as(f32, @floatFromInt(from[1])) - 128) / 127;
        const z = @sqrt(@max(0.01, 1 - x * x - y * y));
        to.* = stored(V3{ x, y, z } / @as(V3, @splat(@sqrt(x * x + y * y + z * z))));
    }
    return level;
}

fn waysOfHeights(gpa: std.mem.Allocator, heights: Field) !Level {
    const level: Level = try .init(gpa, heights.width, heights.height);
    for (level.pixels, 0..) |*to, i| {
        const left, const right, const above, const below = heights.around(@intCast(i));
        const to_right = (heights.values[right] - heights.values[left]) / 2;
        const up = (heights.values[above] - heights.values[below]) / 2;
        to.* = stored(V3{ -to_right, -up, 1 } / @as(V3, @splat(@sqrt(to_right * to_right + up * up + 1))));
    }
    return level;
}

fn stored(way: V3) Pixel {
    const numbers: [3]u16 = @as(@Vector(3, u16), @intFromFloat((way * @as(V3, @splat(0.5)) + @as(V3, @splat(0.5))) * @as(V3, @splat(most))));
    return .{ numbers[0], numbers[1], numbers[2], 0 };
}

fn wayOf(pixel: Pixel) V3 {
    const numbers: V3 = @floatFromInt(@Vector(3, u16){ pixel[0], pixel[1], pixel[2] });
    return numbers * @as(V3, @splat(2.0 / @as(f32, most))) - @as(V3, @splat(1));
}

fn lengthOf(way: V3) f32 {
    return @sqrt(@reduce(.Add, way * way));
}

/// 128 is exactly straight.
fn wayShown(_: void, pixel: Pixel, _: usize) [4]u8 {
    const way = wayOf(pixel);
    const length = @max(lengthOf(way), 1e-3);
    return .{ @intFromFloat(way[0] / length * 127 + 128.5), @intFromFloat(way[1] / length * 127 + 128.5), 0, 0 };
}

/// How rough it is, in the way in which roughness adds up, and the second number.
fn firstRests(gpa: std.mem.Allocator, pictures: *const Pictures) !Level {
    const color = pictures.get(.color).?;
    const level: Level = try .init(gpa, color.width, color.height);
    @memset(level.pixels, .{ spreadOf(0.8), most, 0, 0 });

    if (pictures.get(.rough)) |rough| {
        for (rough.pixels, level.pixels) |from, *to| to.*[0] = spreadOf(@as(f32, @floatFromInt(from[0])) / 255);
    }
    if (pictures.get(.through)) |through| {
        for (through.pixels, level.pixels) |from, *to| to.*[1] = @as(u16, @max(from[0], from[1], from[2])) * 257;
    } else if (pictures.get(.cover) != null) {
        // A bright leaf is a thin one.
        for (color.pixels, level.pixels) |from, *to| to.*[1] = @as(u16, @max(from[0], from[1], from[2])) * 257;
    } else if (pictures.get(.shade)) |shade| {
        for (shade.pixels, level.pixels) |from, *to| to.*[1] = @as(u16, from[0]) * 257;
    }
    return level;
}

fn spreadOf(rough: f32) u16 {
    const squared = rough * rough;
    return @intFromFloat(squared * squared * most);
}

/// Small bumps that are too far away to be seen still spread the light: what differed in direction becomes rough (Toksvig 2004,
/// "Mipmapping Normal Maps", equations 1 and 5).
fn restShown(ways: Level, pixel: Pixel, number: usize) [4]u8 {
    const length = std.math.clamp(lengthOf(wayOf(ways.pixels[number])), 0.01, 1);
    const differed = (1 - length) / length;
    const spread = @min(1, @as(f32, @floatFromInt(pixel[0])) / most + 2 * differed);
    return .{ @intFromFloat(@sqrt(@sqrt(spread)) * 255 + 0.5), @intCast(pixel[1] / 257), 0, 0 };
}
