//! A picture that is not packed, with smaller copies for far away.
const std = @import("std");
const hot = @import("hot");
const Holds = @import("texture.zig").Texture.Holds;
const Picture = @import("picture.zig").Picture;

const Light = @Vector(4, f32);

fn meaningOf(pixel: [4]u8, holds: Holds) Light {
    return switch (holds) {
        .colors => asLight(pixel),
        .numbers => asWritten(pixel),
    };
}

/// As amounts of light, each multiplied by how much is there, so that every pixel may be mixed with those beside it.
fn asLight(from: [4]u8) Light {
    const amounts = comptime amounts: {
        @setEvalBranchQuota(100_000);
        var all: [256]f32 = undefined;
        for (&all, 0..) |*amount, i| {
            const said = @as(f32, @floatFromInt(i)) / 255;
            amount.* = if (said <= 0.04045) said / 12.92 else std.math.pow(f32, (said + 0.055) / 1.055, 2.4);
        }
        break :amounts all;
    };
    const cover = @as(f32, @floatFromInt(from[3])) / 255;
    return .{ amounts[from[0]] * cover, amounts[from[1]] * cover, amounts[from[2]] * cover, cover };
}

fn asWritten(from: [4]u8) Light {
    return @as(Light, @floatFromInt(@as(@Vector(4, u8), from))) / @as(Light, @splat(255));
}

/// The largest first, all in one list.
pub const levelsOf = hot.function("exact.levelsOf", levelsOfNow);

fn levelsOfNow(gpa: std.mem.Allocator, picture: Picture, levels: u32, holds: Holds) std.mem.Allocator.Error![]const [4]f16 {
    var size: usize = 0;
    for (0..levels) |level| size += sideOf(picture.width, level) * sideOf(picture.height, level);
    const pixels = try gpa.alloc([4]f16, size);
    for (pixels[0..picture.pixels.len], picture.pixels) |*to, from| to.* = @as(@Vector(4, f16), @floatCast(meaningOf(from, holds)));

    var larger = pixels[0..picture.pixels.len];
    for (1..levels) |level| {
        const smaller = (larger.ptr + larger.len)[0 .. sideOf(picture.width, level) * sideOf(picture.height, level)];
        halve(larger, .{ sideOf(picture.width, level - 1), sideOf(picture.height, level - 1) }, smaller, sideOf(picture.width, level));
        larger = smaller;
    }
    return pixels;
}

fn sideOf(whole: u32, level: usize) usize {
    return @max(1, whole >> @intCast(level));
}

fn halve(from: []const [4]f16, size: [2]usize, to: [][4]f16, width: usize) void {
    for (to, 0..) |*pixel, i| {
        const x = i % width * 2;
        const y = i / width * 2;
        var sum: Light = @splat(0);
        for ([_][2]usize{ .{ x, y }, .{ x + 1, y }, .{ x, y + 1 }, .{ x + 1, y + 1 } }) |place| {
            const near = from[@min(place[1], size[1] - 1) * size[0] + @min(place[0], size[0] - 1)];
            sum += @as(Light, @floatCast(@as(@Vector(4, f16), near)));
        }
        pixel.* = @as(@Vector(4, f16), @floatCast(sum / @as(Light, @splat(4))));
    }
}
