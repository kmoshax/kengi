const std = @import("std");
const waves = @import("waves.zig");

/// Pixels along each side of a square.
pub const side = 8;
/// How strong each of its waves is, before `divisors` make them as large as they were.
pub const Square = [side * side]i16;

/// How much of a picture is worked out. The first wave of each square is its average, so an eighth of the picture needs no other. Tints that
/// have fewer pixels have fewer in the eighth too.
pub const Detail = enum {
    whole,
    eighth,

    /// Of a square, along each side.
    fn pixels(self: Detail) u32 {
        return if (self == .whole) side else 1;
    }

    fn waves(self: Detail) usize {
        return if (self == .whole) side * side else 1;
    }

    /// How long a side becomes. A square that is only half full is left out.
    pub fn of(self: Detail, length: u32) u32 {
        return @max(1, length * self.pixels() / side);
    }
};

fn shares(amount: u32, size: u32) u32 {
    return (amount + size - 1) / size;
}

/// Brightness, or one of two tints. Tints often have fewer pixels, because eyes hardly notice.
pub const Plane = struct {
    name: u8,
    /// Squares in one group, which covers the same place in all planes.
    wide: u8,
    high: u8,
    /// The most of any plane.
    widest: u8 = 1,
    highest: u8 = 1,
    table: u8,
    /// In the order in which waves are stored. Nothing before the first pass.
    divisors: ?[64]u16 = null,

    squares_across: u32 = 0,
    squares_down: u32 = 0,
    /// The waves of one square after the other, as many as are needed.
    stored: []i16 = &.{},
    detail: Detail = .whole,
    /// Every pixel of all squares, once they are finished, and how many there are in each row.
    pixels: []u8 = &.{},
    across: usize = 0,
    /// The last two rows that were made as wide as the picture. Most are needed for more than one of its rows.
    stretched: [2]Stretched = @splat(.{}),
    /// Pixels that belong to the picture.
    width: u32 = 0,
    height: u32 = 0,

    const Stretched = struct { row: ?usize = null, values: []f32 = &.{} };

    pub fn describe(bytes: *const [3]u8) !Plane {
        const plane: Plane = .{ .name = bytes[0], .wide = bytes[1] >> 4, .high = bytes[1] & 15, .table = bytes[2] };
        const is_right = plane.wide >= 1 and plane.wide <= 4 and plane.high >= 1 and plane.high <= 4 and plane.table < 4;
        return if (is_right) plane else error.BrokenJpeg;
    }

    /// Makes room for a picture of this size.
    pub fn layOut(arena: std.mem.Allocator, planes: []Plane, width: u32, height: u32, detail: Detail) !void {
        var widest: u8 = 1;
        var highest: u8 = 1;
        for (planes) |plane| {
            widest = @max(widest, plane.wide);
            highest = @max(highest, plane.high);
        }
        for (planes) |*plane| {
            plane.widest = widest;
            plane.highest = highest;
            plane.squares_across = shares(width, side * @as(u32, widest)) * plane.wide;
            plane.squares_down = shares(height, side * @as(u32, highest)) * plane.high;
            plane.width = shares(width * plane.wide, widest);
            plane.height = shares(height * plane.high, highest);
            plane.detail = detail;
            plane.stored = try arena.alloc(i16, @as(usize, plane.squares_across) * plane.squares_down * detail.waves());
            @memset(plane.stored, 0);
        }
    }

    pub fn groups(self: *const Plane) struct { u32, u32 } {
        return .{ self.squares_across / self.wide, self.squares_down / self.high };
    }

    pub fn shownSquares(self: *const Plane, _: u32, _: u32) struct { u32, u32 } {
        return .{ shares(self.width, side), shares(self.height, side) };
    }

    /// Only when all waves are wanted.
    pub fn square(self: *const Plane, x: usize, y: usize) *Square {
        std.debug.assert(self.detail == .whole);
        return self.stored[(y * self.squares_across + x) * side * side ..][0 .. side * side];
    }

    pub fn average(self: *const Plane, x: usize, y: usize) *i16 {
        return &self.stored[(y * self.squares_across + x) * self.detail.waves()];
    }

    pub fn finish(self: *Plane, arena: std.mem.Allocator) !void {
        const detail = self.detail;
        const factors = waves.factorsOf(&(self.divisors orelse return error.BrokenJpeg));
        self.across = self.squares_across * detail.pixels();
        self.pixels = try arena.alloc(u8, self.across * self.squares_down * detail.pixels());
        self.width = detail.of(self.width);
        self.height = detail.of(self.height);

        switch (detail) {
            .whole => for (0..self.squares_down) |row| for (0..self.squares_across) |column| {
                waves.add(self.square(column, row), &factors, self.pixels[(row * self.across + column) * side ..], self.across);
            },
            .eighth => for (self.stored, self.pixels) |stored, *pixel| {
                pixel.* = waves.average(stored, &factors);
            },
        }
    }

    fn isWhole(self: *const Plane) bool {
        return self.wide == self.widest and self.high == self.highest;
    }

    /// One row of the picture. Where this plane has fewer pixels, what is between them.
    pub fn writeRow(self: *Plane, arena: std.mem.Allocator, y: usize, out: []f32) !void {
        if (self.isWhole()) {
            for (out, self.pixelsOf(y)[0..out.len]) |*value, pixel| value.* = @floatFromInt(pixel);
            return;
        }
        const above, const below, const down = between(y, self.high, self.highest, self.height);
        const first = try self.stretch(arena, above, out.len);
        const second = try self.stretch(arena, below, out.len);
        for (out, first, second) |*value, over, under| value.* = std.math.lerp(over, under, down);
    }

    fn pixelsOf(self: *const Plane, row: usize) []const u8 {
        return self.pixels[row * self.across ..][0..self.across];
    }

    /// Two rows that follow each other never take each other's place.
    fn stretch(self: *Plane, arena: std.mem.Allocator, row: usize, wide: usize) ![]const f32 {
        const kept = &self.stretched[row % 2];
        if (kept.row == row) return kept.values;
        if (kept.values.len == 0) kept.values = try arena.alloc(f32, wide);
        kept.row = row;

        const pixels = self.pixelsOf(row);
        for (kept.values, 0..) |*value, x| {
            const left, const right, const aside = between(x, self.wide, self.widest, self.width);
            value.* = std.math.lerp(@as(f32, @floatFromInt(pixels[left])), @as(f32, @floatFromInt(pixels[right])), aside);
        }
        return kept.values;
    }

    /// The two pixels of this plane next to one of the picture, and how near it is to the second.
    fn between(at: usize, own: u8, most: u8, count: u32) struct { usize, usize, f32 } {
        const share = @as(f32, @floatFromInt(own)) / @as(f32, @floatFromInt(most));
        const place = @max(0, (@as(f32, @floatFromInt(at)) + 0.5) * share - 0.5);
        const first: usize = @min(@as(usize, @intFromFloat(place)), count - 1);
        return .{ first, @min(first + 1, count - 1), place - @floor(place) };
    }
};
