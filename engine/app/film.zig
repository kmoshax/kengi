//! Several moments on one sheet, to see how something moves.
const std = @import("std");
const png = @import("images").png;

/// Each picture is this many times smaller on the sheet.
const smaller = 2;

pub const Film = struct {
    count: u32 = 0,
    /// Seconds from one picture to the next.
    gap: f32 = 0,

    /// "6x0.05" is six pictures, 0.05 seconds apart.
    pub fn parse(text: []const u8) !Film {
        const count, const gap = std.mem.cutScalar(u8, text, 'x') orelse return error.UnknownOption;
        return .{ .count = try std.fmt.parseInt(u32, count, 10), .gap = try std.fmt.parseFloat(f32, gap) };
    }

    pub fn length(self: Film) f32 {
        return @as(f32, @floatFromInt(self.count -| 1)) * self.gap;
    }

    fn columns(self: Film) u32 {
        return if (self.count <= 4) @min(self.count, 2) else 3;
    }
};

pub const Sheet = struct {
    gpa: std.mem.Allocator,
    film: Film,
    pixels: []u8,
    /// Of one picture on the sheet.
    width: u32,
    height: u32,
    taken: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, film: Film, width: u32, height: u32) !Sheet {
        const small_width = width / smaller;
        const small_height = height / smaller;
        const rows = (film.count + film.columns() - 1) / film.columns();
        const pixels = try gpa.alloc(u8, @as(usize, small_width) * film.columns() * small_height * rows * 4);
        @memset(pixels, 255);
        return .{ .gpa = gpa, .film = film, .pixels = pixels, .width = small_width, .height = small_height };
    }

    pub fn free(self: *Sheet) void {
        self.gpa.free(self.pixels);
    }

    pub fn isFull(self: *const Sheet) bool {
        return self.taken == self.film.count;
    }

    /// Whether the next picture is due, so many seconds after the first.
    pub fn wants(self: *const Sheet, seconds: f32) bool {
        return !self.isFull() and seconds >= @as(f32, @floatFromInt(self.taken)) * self.film.gap;
    }

    pub fn add(self: *Sheet, picture: []const u8) void {
        const columns = self.film.columns();
        const left = self.taken % columns * self.width;
        const top = self.taken / columns * self.height;
        for (0..self.height) |y| {
            for (0..self.width) |x| {
                const to = ((top + y) * self.width * columns + left + x) * 4;
                self.pixels[to..][0..4].* = average(picture, self.width * smaller, x * smaller, y * smaller);
            }
        }
        self.taken += 1;
    }

    /// Only the rows that have pictures.
    pub fn save(self: *const Sheet, io: std.Io, path: []const u8) !void {
        const columns = self.film.columns();
        const width = self.width * columns;
        const height = (self.taken + columns - 1) / columns * self.height;
        try png.write(self.gpa, io, path, self.pixels[0 .. @as(usize, width) * height * 4], width, height);
    }
};

fn average(picture: []const u8, width: usize, left: usize, top: usize) [4]u8 {
    var sum: [4]u32 = @splat(0);
    for (0..smaller) |y| {
        for (0..smaller) |x| {
            const pixel = picture[((top + y) * width + left + x) * 4 ..][0..4];
            for (&sum, pixel) |*all, value| all.* += value;
        }
    }
    var result: [4]u8 = undefined;
    for (&result, sum) |*value, all| value.* = @intCast(all / (smaller * smaller));
    return result;
}
