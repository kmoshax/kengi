//! Reads JPEG files, baseline and progressive. Such a file is a chain of parts, and a mark before each says what it is. The
//! picture is stored as waves in squares of 8 by 8 pixels: `squares.zig` reads them, and `waves.zig` turns them into brightness.
const std = @import("std");
const Bits = @import("jpeg/bits.zig").Bits;
const Codes = @import("jpeg/codes.zig").Codes;
const Pass = @import("jpeg/pass.zig").Pass;
const Plane = @import("jpeg/plane.zig").Plane;
const Detail = @import("jpeg/plane.zig").Detail;
const Picture = @import("picture.zig").Picture;
const Size = @import("picture.zig").Size;
const largest_side = @import("picture.zig").largest_side;

pub const begin_mark = "\xff\xd8";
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

pub fn read(gpa: std.mem.Allocator, file: []const u8, detail: Detail) !Picture {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var reader: Reader = .{ .arena = arena.allocator(), .parts = .of(file), .detail = detail };
    while (try reader.readPart()) {}
    return reader.finish(gpa);
}

/// Looks no further than it has to.
pub fn sizeOf(file: []const u8) !Size {
    var parts: Parts = .of(file);
    while (true) switch (try parts.nextMark()) {
        .begin => {},
        .end => return error.BrokenJpeg,
        .baseline, .extended, .progressive => return (try Shape.read(try parts.takeBody())).size,
        else => _ = try parts.takeBody(),
    };
}

const Parts = struct {
    rest: []const u8,

    fn of(file: []const u8) Parts {
        return .{ .rest = file[begin_mark.len..] };
    }

    fn nextMark(self: *Parts) !Mark {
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

    fn takeBody(self: *Parts) ![]const u8 {
        const size = try number(self.rest, 0);
        if (size < 2 or size > self.rest.len) return error.BrokenJpeg;
        defer self.rest = self.rest[size..];
        return self.rest[2..size];
    }
};

const Shape = struct {
    size: Size,
    /// What is known about each plane.
    planes: []const [3]u8,

    fn read(bytes: []const u8) !Shape {
        if (bytes.len < 6) return error.BrokenJpeg;
        if (bytes[0] != 8) return error.UnknownKindOfJpeg;
        const size: Size = .{ .width = try number(bytes, 3), .height = try number(bytes, 1) };
        if (size.width == 0 or size.height == 0) return error.BrokenJpeg;
        if (size.width > largest_side or size.height > largest_side) return error.PictureTooLarge;

        const count = bytes[5];
        if (count != 1 and count != most_planes) return error.UnknownKindOfJpeg;
        if (bytes.len < 6 + @as(usize, count) * 3) return error.BrokenJpeg;
        return .{ .size = size, .planes = std.mem.bytesAsSlice([3]u8, bytes[6..][0 .. @as(usize, count) * 3]) };
    }
};

const Reader = struct {
    arena: std.mem.Allocator,
    parts: Parts,
    detail: Detail,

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
        const mark = try self.parts.nextMark();
        if (mark.isUnknownWay()) return error.UnknownKindOfJpeg;
        if (mark == .end) return false;
        if (mark == .begin) return true;

        const body = try self.parts.takeBody();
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

    fn readShape(self: *Reader, bytes: []const u8, is_progressive: bool) !void {
        if (self.planes.len > 0) return error.BrokenJpeg;
        const shape: Shape = try .read(bytes);
        const planes = try self.arena.alloc(Plane, shape.planes.len);
        for (planes, shape.planes) |*plane, *about| plane.* = try .describe(about);
        try Plane.layOut(self.arena, planes, shape.size.width, shape.size.height, self.detail);

        self.width = shape.size.width;
        self.height = shape.size.height;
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

        var pass: Pass = .{ .bits = .{ .bytes = self.parts.rest }, .restarts = self.restarts, .is_progressive = self.is_progressive };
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
        if (self.detail == .eighth) {
            const brings_averages = pass.from == 0;
            if (!brings_averages) return;
            if (!self.is_progressive) try self.stepOverWaves(pass.parts[0..count]);
        }

        try pass.read(self.width, self.height);
        self.parts.rest = pass.bits.unread();
    }

    fn stepOverWaves(self: *Reader, parts: []Pass.Part) !void {
        for (parts) |*part| {
            const steps = try self.arena.create(Codes.Steps);
            steps.* = .of(part.other orelse return error.BrokenJpeg);
            part.steps = steps;
        }
    }

    fn finish(self: *Reader, gpa: std.mem.Allocator) !Picture {
        if (self.planes.len == 0) return error.BrokenJpeg;
        for (self.planes) |*plane| try plane.finish(self.arena);
        self.width = self.detail.of(self.width);
        self.height = self.detail.of(self.height);

        const picture: Picture = try .init(gpa, self.width, self.height);
        errdefer picture.free(gpa);

        const lines = try self.arena.alloc(f32, @as(usize, self.width) * self.planes.len);
        for (0..self.height) |y| {
            for (self.planes, 0..) |*plane, i| try plane.writeRow(self.arena, y, lines[i * self.width ..][0..self.width]);
            const row = picture.pixels[y * self.width ..][0..self.width];
            const at_once = 16;
            const together = row.len / at_once * at_once;
            var x: usize = 0;
            while (x < together) : (x += at_once) row[x..][0..at_once].* = self.colors(at_once, lines, x);
            while (x < row.len) : (x += 1) row[x..][0..1].* = self.colors(1, lines, x);
        }
        return picture;
    }

    /// Of so many pixels in a row, from the one at `x` on.
    fn colors(self: *const Reader, comptime count: usize, lines: []const f32, x: usize) [count][4]u8 {
        const Numbers = @Vector(count, f32);
        const first: Numbers = lines[x..][0..count].*;
        const solid: @Vector(count, u8) = @splat(255);
        if (self.planes.len == 1) {
            const gray = bytesOf(first);
            return @bitCast(std.simd.interlace(.{ gray, gray, gray, solid }));
        }

        const second: Numbers = lines[self.width + x ..][0..count].*;
        const third: Numbers = lines[2 * self.width + x ..][0..count].*;
        if (self.is_rgb) return @bitCast(std.simd.interlace(.{ bytesOf(first), bytesOf(second), bytesOf(third), solid }));

        // Brightness, and how much bluer and redder it is than gray.
        const bluer = second - all(Numbers, 128);
        const redder = third - all(Numbers, 128);
        const red = first + all(Numbers, 1.402) * redder;
        const green = first - all(Numbers, 0.344136) * bluer - all(Numbers, 0.714136) * redder;
        const blue = first + all(Numbers, 1.772) * bluer;
        return @bitCast(std.simd.interlace(.{ bytesOf(red), bytesOf(green), bytesOf(blue), solid }));
    }
};

fn bytesOf(numbers: anytype) @Vector(@typeInfo(@TypeOf(numbers)).vector.len, u8) {
    const Numbers = @TypeOf(numbers);
    return @intFromFloat(@min(@max(numbers + all(Numbers, 0.5), all(Numbers, 0)), all(Numbers, 255)));
}

fn all(comptime Numbers: type, value: f32) Numbers {
    return @splat(value);
}

fn number(bytes: []const u8, at: usize) !u16 {
    if (at + 2 > bytes.len) return error.BrokenJpeg;
    return std.mem.readInt(u16, bytes[at..][0..2], .big);
}
