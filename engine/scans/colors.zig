//! The colours of a scan, and how high it is there or, for a sheet of leaves, where there is something at all.
const std = @import("std");
const images = @import("images");
const Level = @import("level.zig").Level;
const Pixel = @import("level.zig").Pixel;
const most = @import("level.zig").most;
const Pictures = @import("making.zig").Pictures;
const inRows = @import("rows.zig").inRows;

pub const Colors = struct {
    average: [3]f32,
    in_rows: bool,

    /// Writes all sizes into `out`, the largest first.
    pub fn pack(gpa: std.mem.Allocator, pictures: *const Pictures, out: []u8) !Colors {
        const is_sheet = pictures.get(.cover) != null;
        const levels = try levelsOf(gpa, pictures);
        defer {
            for (levels) |level| level.free(gpa);
            gpa.free(levels);
        }
        if (is_sheet) spreadColors(levels);

        const cover = if (is_sheet) shareAbove(levels[0], most / 2) else 0;
        var rest = out;
        for (levels) |level| {
            const shown = try level.picture(gpa, Look{ .fuller = if (is_sheet) fullerFor(level, cover) else 1 }, Look.of);
            defer shown.free(gpa);
            const size = images.packedSize(level.width, level.height);
            images.bc7.pack(shown, rest[0..size]);
            rest = rest[size..];
        }
        return .{
            .average = levels[levels.len - 1].average()[0..3].*,
            .in_rows = !is_sheet and pictures.get(.height) != null and inRows(levels),
        };
    }

    fn levelsOf(gpa: std.mem.Allocator, pictures: *const Pictures) ![]Level {
        const is_sheet = pictures.get(.cover) != null;
        var levels: std.ArrayList(Level) = .empty;
        errdefer {
            for (levels.items) |level| level.free(gpa);
            levels.deinit(gpa);
        }
        try levels.append(gpa, try first(gpa, pictures));
        while (true) {
            const last = levels.items[levels.items.len - 1];
            if (@max(last.width, last.height) < 8) return levels.toOwnedSlice(gpa);
            try levels.ensureUnusedCapacity(gpa, 1);
            levels.appendAssumeCapacity(try last.halved(gpa, is_sheet));
        }
    }

    fn first(gpa: std.mem.Allocator, pictures: *const Pictures) !Level {
        const color = pictures.get(.color).?;
        const level: Level = try .init(gpa, color.width, color.height);
        for (color.pixels, level.pixels) |shown, *pixel| pixel.* = .{ light_of[shown[0]], light_of[shown[1]], light_of[shown[2]], most / 2 };

        if (pictures.get(.cover)) |cover| {
            for (cover.pixels, level.pixels) |shown, *pixel| pixel.*[3] = @as(u16, shown[0]) * 257;
        } else if (pictures.get(.height)) |height| {
            const stretched = wholeRange(height);
            for (height.pixels, level.pixels) |shown, *pixel| pixel.*[3] = stretched[shown[0]];
        }
        return level;
    }
};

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

fn shareAbove(level: Level, limit: u16) f32 {
    var count: usize = 0;
    for (level.pixels) |pixel| count += @intFromBool(pixel[3] > limit);
    return @as(f32, @floatFromInt(count)) / @as(f32, @floatFromInt(level.pixels.len));
}

/// Thin things vanish when a picture gets smaller. This makes each size cover as much as the largest one does (after Castaño).
fn fullerFor(level: Level, cover: f32) f32 {
    var low: u16 = 0;
    var high: u16 = most;
    while (high - low > 16) {
        const limit = low + (high - low) / 2;
        if (shareAbove(level, limit) > cover) low = limit else high = limit;
    }
    return @as(f32, most / 2) / @as(f32, @floatFromInt(@max(high, 256)));
}

/// How the numbers are written into a picture of 8 bits.
const Look = struct {
    fuller: f32,

    fn of(self: Look, pixel: Pixel, _: usize) [4]u8 {
        const cover = @min(@as(f32, @floatFromInt(pixel[3])) * self.fuller, most);
        return .{ shown_as[pixel[0]], shown_as[pixel[1]], shown_as[pixel[2]], @intFromFloat(cover / 257 + 0.5) };
    }
};

/// Pictures hold colours as a screen shows them. Only light can be added up.
const light_of: [256]u16 = made: {
    @setEvalBranchQuota(100_000);
    var table: [256]u16 = undefined;
    for (&table, 0..) |*light, shown| light.* = @intFromFloat(lightOf(@as(f32, shown) / 255.0) * most + 0.5);
    break :made table;
};

fn lightOf(shown: f32) f32 {
    return if (shown <= 0.04045) shown / 12.92 else std.math.pow(f32, (shown + 0.055) / 1.055, 2.4);
}

const shown_as: [most + 1]u8 = made: {
    @setEvalBranchQuota(1_000_000);
    var table: [most + 1]u8 = undefined;
    var shown: usize = 0;
    for (&table, 0..) |*to, light| {
        while (shown < 255 and light * 2 > @as(usize, light_of[shown]) + light_of[shown + 1]) shown += 1;
        to.* = shown;
    }
    break :made table;
};
