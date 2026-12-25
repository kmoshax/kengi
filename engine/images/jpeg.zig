//! Reads JPEG files, baseline and progressive. Such a file is a chain of parts, and a mark before each says what it is. The
//! picture is stored as waves in squares of 8 by 8 pixels: `squares.zig` reads them, and `waves.zig` turns them into brightness.
const std = @import("std");
const Bits = @import("jpeg/bits.zig").Bits;
const Codes = @import("jpeg/codes.zig").Codes;
const Pass = @import("jpeg/pass.zig").Pass;
const Plane = @import("jpeg/plane.zig").Plane;
const Picture = @import("picture.zig").Picture;
const largest_side = @import("picture.zig").largest_side;

const begin_mark = "\xff\xd8";
const most_planes = 3;
/// More than any program writes. A damaged file could ask for a million.
const most_passes = 200;

const Mark = enum(u8) {
    baseline = 0xc0,
    extended = 0xc1,
    progressive = 0xc2,
    codes = 0xc4,
    begin = 0xd8,
    end = 0xd9,
    pass = 0xda,
    divisors = 0xdb,
    restarts = 0xdd,
    adobe = 0xee,
    _,

    /// Other ways to store a picture, which no camera and hardly any program uses.
    fn isUnknownWay(self: Mark) bool {
        return switch (@backingInt(self)) {
            0xc3, 0xc5...0xc7, 0xc9...0xcb, 0xcd...0xcf => true,
            else => false,
        };
    }
};

pub fn read(gpa: std.mem.Allocator, file: []const u8) !Picture {
    if (!std.mem.startsWith(u8, file, begin_mark)) return error.NotAJpeg;

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var reader: Reader = .{ .arena = arena.allocator(), .rest = file[begin_mark.len..] };
    while (try reader.readPart()) {}
    return reader.finish(gpa);
}

const Reader = struct {
    arena: std.mem.Allocator,
    rest: []const u8,

    width: u32 = 0,
    height: u32 = 0,
    is_progressive: bool = false,
    planes: []Plane = &.{},
    passes: u32 = 0,

    /// Tables that later parts name by their number.
    divisors: [4]?[64]u16 = @splat(null),
    first_codes: [4]?Codes = @splat(null),
    other_codes: [4]?Codes = @splat(null),
    /// Damage can be limited to so many groups of squares. 0 when it is not.
    restarts: u32 = 0,
    is_rgb: bool = false,

    /// False after the last one.
    fn readPart(self: *Reader) !bool {
        const mark = try self.nextMark();
        if (mark.isUnknownWay()) return error.UnknownKindOfJpeg;
        if (mark == .end) return false;
        if (mark == .begin) return true;

        const body = try self.takeBody();
        switch (mark) {
            .baseline, .extended, .progressive => try self.readShape(body, mark == .progressive),
            .codes => try self.readCodes(body),
            .divisors => try self.readDivisors(body),
            .restarts => self.restarts = try number(body, 0),
            .adobe => self.readAdobe(body),
            .pass => try self.readPass(body),
            else => {},
        }
        return true;
    }

    fn nextMark(self: *Reader) !Mark {
        while (true) {
            const before = std.mem.findScalar(u8, self.rest, 0xff) orelse return error.BrokenJpeg;
            const at = std.mem.findNonePos(u8, self.rest, before, "\xff") orelse return error.BrokenJpeg;
            const mark = self.rest[at];
            self.rest = self.rest[at + 1 ..];
            // Zero stands for a brightness that looked like a mark, and the others are left over from a pass.
            const is_inside_pass = mark == 0 or (mark >= 0xd0 and mark <= 0xd7);
            if (!is_inside_pass) return @fromBackingInt(mark);
        }
    }

    fn takeBody(self: *Reader) ![]const u8 {
        const size = try number(self.rest, 0);
        if (size < 2 or size > self.rest.len) return error.BrokenJpeg;
        defer self.rest = self.rest[size..];
        return self.rest[2..size];
    }

    fn readShape(self: *Reader, bytes: []const u8, is_progressive: bool) !void {
        if (self.planes.len > 0 or bytes.len < 6) return error.BrokenJpeg;
        if (bytes[0] != 8) return error.UnknownKindOfJpeg;
        self.height = try number(bytes, 1);
        self.width = try number(bytes, 3);
        if (self.width == 0 or self.height == 0) return error.BrokenJpeg;
        if (self.width > largest_side or self.height > largest_side) return error.PictureTooLarge;

        const count = bytes[5];
        if (count != 1 and count != most_planes) return error.UnknownKindOfJpeg;
        if (bytes.len < 6 + @as(usize, count) * 3) return error.BrokenJpeg;

        const planes = try self.arena.alloc(Plane, count);
        for (planes, 0..) |*plane, i| plane.* = try .describe(bytes[6 + i * 3 ..][0..3]);
        try Plane.layOut(self.arena, planes, self.width, self.height);
        self.planes = planes;
        self.is_progressive = is_progressive;
    }

    fn readDivisors(self: *Reader, bytes: []const u8) !void {
        var rest = bytes;
        while (rest.len > 0) {
            const is_wide = rest[0] >> 4 != 0;
            const place = rest[0] & 15;
            const size: usize = if (is_wide) 128 else 64;
            if (place >= self.divisors.len or rest.len < 1 + size) return error.BrokenJpeg;

            var table: [64]u16 = undefined;
            for (&table, 0..) |*divisor, i| divisor.* = if (is_wide) try number(rest, 1 + i * 2) else rest[1 + i];
            self.divisors[place] = table;
            rest = rest[1 + size ..];
        }
    }

    fn readCodes(self: *Reader, bytes: []const u8) !void {
        var rest = bytes;
        while (rest.len > 0) {
            const tables = if (rest[0] >> 4 == 0) &self.first_codes else &self.other_codes;
            const place = rest[0] & 15;
            if (place >= tables.len) return error.BrokenJpeg;

            const codes, const used = try Codes.read(rest[1..]);
            tables[place] = codes;
            rest = rest[1 + used ..];
        }
    }

    /// Photoshop says here when the colours are not split into brightness and tint.
    fn readAdobe(self: *Reader, bytes: []const u8) void {
        if (bytes.len >= 12 and std.mem.startsWith(u8, bytes, "Adobe")) self.is_rgb = bytes[11] == 0;
    }

    fn readPass(self: *Reader, bytes: []const u8) !void {
        self.passes += 1;
        if (self.planes.len == 0 or self.passes > most_passes) return error.BrokenJpeg;

        var pass: Pass = .{ .bits = .{ .bytes = self.rest }, .restarts = self.restarts, .is_progressive = self.is_progressive };
        if (bytes.len < 1 or bytes[0] == 0 or bytes[0] > self.planes.len) return error.BrokenJpeg;
        const count = bytes[0];
        if (bytes.len < 4 + @as(usize, count) * 2) return error.BrokenJpeg;
        for (0..count) |i| {
            const name = bytes[1 + i * 2];
            const tables = bytes[2 + i * 2];
            if (tables >> 4 >= self.first_codes.len or tables & 15 >= self.other_codes.len) return error.BrokenJpeg;

            const plane = for (self.planes) |*plane| {
                if (plane.name == name) break plane;
            } else return error.BrokenJpeg;
            if (plane.divisors == null) plane.divisors = self.divisors[plane.table] orelse return error.BrokenJpeg;
            pass.add(.{
                .plane = plane,
                .first = if (self.first_codes[tables >> 4]) |*codes| codes else null,
                .other = if (self.other_codes[tables & 15]) |*codes| codes else null,
            });
        }
        try pass.choose(bytes[1 + @as(usize, count) * 2 ..][0..3]);

        try pass.read(self.width, self.height);
        self.rest = pass.bits.unread();
    }

    fn finish(self: *Reader, gpa: std.mem.Allocator) !Picture {
        if (self.planes.len == 0) return error.BrokenJpeg;
        for (self.planes) |*plane| try plane.finish(self.arena);

        const picture: Picture = try .init(gpa, self.width, self.height);
        errdefer picture.free(gpa);

        const lines = try self.arena.alloc(f32, @as(usize, self.width) * self.planes.len);
        for (0..self.height) |y| {
            for (self.planes, 0..) |*plane, i| plane.writeRow(y, lines[i * self.width ..][0..self.width]);
            self.paint(lines, picture.pixels[y * self.width ..][0..self.width]);
        }
        return picture;
    }

    fn paint(self: *const Reader, lines: []const f32, row: [][4]u8) void {
        const width = row.len;
        if (self.planes.len == 1) {
            for (row, lines) |*pixel, light| pixel.* = .{ byte(light), byte(light), byte(light), 255 };
            return;
        }
        for (row, lines[0..width], lines[width..][0..width], lines[width * 2 ..][0..width]) |*pixel, first, second, third| {
            pixel.* = if (self.is_rgb) .{ byte(first), byte(second), byte(third), 255 } else colorOf(first, second - 128, third - 128);
        }
    }
};

/// From brightness, and how much bluer and redder it is than gray.
fn colorOf(light: f32, bluer: f32, redder: f32) [4]u8 {
    return .{ byte(light + 1.402 * redder), byte(light - 0.344136 * bluer - 0.714136 * redder), byte(light + 1.772 * bluer), 255 };
}

fn byte(value: f32) u8 {
    return @intFromFloat(std.math.clamp(value + 0.5, 0, 255));
}

fn number(bytes: []const u8, at: usize) !u16 {
    if (at + 2 > bytes.len) return error.BrokenJpeg;
    return std.mem.readInt(u16, bytes[at..][0..2], .big);
}
