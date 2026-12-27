//! The colours of a scan, and how high it is there or, for a sheet of leaves, where there is something at all. For what has bare metal
//! somewhere, how much of it is that.
const std = @import("std");
const images = @import("images");
const Level = @import("level.zig").Level;
const Pixel = @import("level.zig").Pixel;
const most = @import("level.zig").most;
const Field = @import("field.zig").Field;

/// The number that is kept beside the three of a colour.
pub const Fourth = union(enum) {
    /// The same everywhere.
    nothing,
    height: images.Picture,
    /// Where there is something at all.
    cover: images.Picture,
    /// How much of it is bare metal.
    metal: images.Picture,
    /// Where the second thing of a painted picture lies.
    second: Field,
};

pub const Colors = struct {
    /// Writes all sizes into `out`, the largest first, and returns the average as light.
    pub fn pack(gpa: std.mem.Allocator, color: images.Picture, fourth: Fourth, out: []u8) ![3]f32 {
        const has_holes = fourth == .cover;
        const levels = try levelsOf(gpa, color, fourth);
        defer {
            for (levels) |level| level.free(gpa);
            gpa.free(levels);
        }
        if (has_holes) spreadColors(levels);

        const shown_of = try allShown(gpa);
        defer gpa.free(shown_of);
        var rest = out;
        for (levels) |level| {
            const shown = try level.picture(gpa, shown_of, look);
            defer shown.free(gpa);
            const size = images.packedSize(level.width, level.height);
            images.bc7.pack(shown, rest[0..size]);
            rest = rest[size..];
        }
        return levels[levels.len - 1].average()[0..3].*;
    }

    fn levelsOf(gpa: std.mem.Allocator, color: images.Picture, fourth: Fourth) ![]Level {
        var levels: std.ArrayList(Level) = .empty;
        errdefer {
            for (levels.items) |level| level.free(gpa);
            levels.deinit(gpa);
        }
        try levels.append(gpa, try first(gpa, color, fourth));
        while (true) {
            const last = levels.items[levels.items.len - 1];
            if (@max(last.width, last.height) < 8) return levels.toOwnedSlice(gpa);
            try levels.ensureUnusedCapacity(gpa, 1);
            levels.appendAssumeCapacity(try last.halved(gpa, fourth == .cover));
        }
    }

    fn first(gpa: std.mem.Allocator, color: images.Picture, fourth: Fourth) !Level {
        const level: Level = try .init(gpa, color.width, color.height);
        for (color.pixels, level.pixels) |shown, *pixel| pixel.* = .{ light_of[shown[0]], light_of[shown[1]], light_of[shown[2]], most / 2 };

        switch (fourth) {
            .nothing => {},
            .height => |height| {
                const stretched = wholeRange(height);
                for (height.pixels, level.pixels) |shown, *pixel| pixel.*[3] = stretched[shown[0]];
            },
            .cover => |cover| for (cover.pixels, level.pixels) |shown, *pixel| {
                pixel.*[3] = withoutNoise(shown[0]);
            },
            .metal => |metal| for (metal.pixels, level.pixels) |shown, *pixel| {
                pixel.*[3] = @as(u16, shown[0]) * 257;
            },
            .second => |shares| for (shares.values, level.pixels) |share, *pixel| {
                pixel.*[3] = @intFromFloat(std.math.clamp(share, 0, 1) * most);
            },
        }
        return level;
    }
};

/// Around the edge of a leaf JPEG leaves traces, from which single dots would stand beside it.
fn withoutNoise(cover: u8) u16 {
    const noise = 0.08;
    const share = (@as(f32, @floatFromInt(cover)) / 255 - noise) / (1 - 2 * noise);
    return @intFromFloat(std.math.clamp(share, 0, 1) * most);
}

/// From what is lowest to what is highest, so that heights of different scans can be compared. A few pixels may be outside.
fn wholeRange(height: images.Picture) [256]u16 {
    var counts: [256]u32 = @splat(0);
    for (height.pixels) |pixel| counts[pixel[0]] += 1;

    const outside = height.pixels.len / 200;
    const low = placeOfShare(&counts, outside);
    const high = placeOfShare(&counts, height.pixels.len - outside);
    var stretched: [256]u16 = undefined;
    for (&stretched, 0..) |*to, from| {
        const share = (@as(f32, @floatFromInt(from)) - low) / @max(1, high - low);
        to.* = @intFromFloat(std.math.clamp(share, 0, 1) * most);
    }
    return stretched;
}

fn placeOfShare(counts: *const [256]u32, share: usize) f32 {
    var sum: usize = 0;
    for (counts, 0..) |count, value| {
        sum += count;
        if (sum > share) return @floatFromInt(value);
    }
    return 255;
}

/// Around a leaf there may be any colour, and pixels between the two would take half of it. So it gets that of the nearest leaf.
fn spreadColors(levels: []const Level) void {
    var number = levels.len - 1;
    while (number > 0) : (number -= 1) {
        const from = levels[number];
        const to = levels[number - 1];
        for (0..to.height) |y| {
            const wide = from.row(@min(y / 2, from.height - 1));
            for (to.row(y), 0..) |*pixel, x| {
                const cover = pixel.*[3];
                if (cover > most / 2) continue;
                pixel.* = wide[@min(x / 2, from.width - 1)];
                pixel.*[3] = cover;
            }
        }
    }
}

/// How the numbers are written into a picture of 8 bits.
fn look(shown_of: ShownOf, pixel: Pixel, _: usize) [4]u8 {
    return .{ shown_of[pixel[0]], shown_of[pixel[1]], shown_of[pixel[2]], @intCast((@as(u32, pixel[3]) + 128) / 257) };
}

/// Pictures hold colours as a screen shows them. Only light can be added up.
pub const light_of: [256]u16 = made: {
    @setEvalBranchQuota(100_000);
    var table: [256]u16 = undefined;
    for (&table, 0..) |*light, shown| light.* = @intFromFloat(lightOf(@as(f32, shown) / 255.0) * most + 0.5);
    break :made table;
};

fn lightOf(shown: f32) f32 {
    return if (shown <= 0.04045) shown / 12.92 else std.math.pow(f32, (shown + 0.055) / 1.055, 2.4);
}

/// For every light the number of a screen that is nearest to it.
pub const ShownOf = *const [most + 1]u8;

/// The compiler would need half a minute for it, and a program a few millionths of a second. The caller frees it.
pub fn allShown(gpa: std.mem.Allocator) !ShownOf {
    const table = try gpa.create([most + 1]u8);
    var first: usize = 0;
    for (light_of[0..255], light_of[1..], 0..) |light, next, shown| {
        const end = (@as(usize, light) + next) / 2 + 1;
        @memset(table[first..end], @intCast(shown));
        first = end;
    }
    @memset(table[first..], 255);
    return table;
}
