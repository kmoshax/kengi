const std = @import("std");
const Picture = @import("picture.zig").Picture;
const Size = @import("picture.zig").Size;

pub const signature = "\x89PNG\r\n\x1a\n";
const largest_side = @import("picture.zig").largest_side;

const Kind = enum(u8) { gray = 0, color = 2, palette = 3, gray_alpha = 4, color_alpha = 6 };

const Header = struct {
    width: u32,
    height: u32,
    bits: u8,
    kind: Kind,

    fn read(body: []const u8) !Header {
        if (body.len < 13) return error.BrokenPng;
        const header: Header = .{
            .width = std.mem.readInt(u32, body[0..4], .big),
            .height = std.mem.readInt(u32, body[4..8], .big),
            .bits = body[8],
            .kind = std.enums.fromInt(Kind, body[9]) orelse return error.BrokenPng,
        };
        const interlaced = body[12] != 0;
        if (interlaced) return error.InterlacedPng;

        if (header.width == 0 or header.height == 0) return error.BrokenPng;
        if (header.width > largest_side or header.height > largest_side) return error.PictureTooLarge;
        switch (header.bits) {
            8 => {},
            16 => if (header.kind == .palette) return error.BrokenPng,
            1, 2, 4 => if (header.kind != .palette and header.kind != .gray) return error.BrokenPng,
            else => return error.BrokenPng,
        }
        return header;
    }

    fn channels(self: Header) usize {
        return switch (self.kind) {
            .gray, .palette => 1,
            .gray_alpha => 2,
            .color => 3,
            .color_alpha => 4,
        };
    }

    fn rowBytes(self: Header) usize {
        return (self.width * self.channels() * self.bits + 7) / 8;
    }

    fn pixelBytes(self: Header) usize {
        return @max(1, self.channels() * self.bits / 8);
    }
};

const Palette = struct {
    colors: []const u8 = "",
    alphas: []const u8 = "",

    fn at(self: Palette, index: u8) ![4]u8 {
        const first = @as(usize, index) * 3;
        if (first + 3 > self.colors.len) return error.BrokenPng;
        const alpha = if (index < self.alphas.len) self.alphas[index] else 255;
        return .{ self.colors[first], self.colors[first + 1], self.colors[first + 2], alpha };
    }
};

/// The header is always the first part, and before it stand its length and its name.
pub fn sizeOf(file: []const u8) !Size {
    const before = signature.len + 4 + "IHDR".len;
    if (file.len < before) return error.BrokenPng;
    const header: Header = try .read(file[before..]);
    return .{ .width = header.width, .height = header.height };
}

pub fn read(gpa: std.mem.Allocator, file: []const u8) !Picture {
    var header: ?Header = null;
    var palette: Palette = .{};
    var squeezed: std.ArrayList(u8) = .empty;
    defer squeezed.deinit(gpa);

    var rest = file[signature.len..];
    while (rest.len >= 12) {
        const size = std.mem.readInt(u32, rest[0..4], .big);
        if (size > rest.len - 12) return error.BrokenPng;
        const name = rest[4..8];
        const body = rest[8..][0..size];

        if (std.mem.eql(u8, name, "IHDR")) header = try .read(body);
        if (std.mem.eql(u8, name, "PLTE")) palette.colors = body;
        if (std.mem.eql(u8, name, "tRNS")) palette.alphas = body;
        if (std.mem.eql(u8, name, "IDAT")) try squeezed.appendSlice(gpa, body);
        rest = rest[size + 12 ..];
    }
    return unpack(gpa, header orelse return error.BrokenPng, palette, squeezed.items);
}

fn unpack(gpa: std.mem.Allocator, header: Header, palette: Palette, squeezed: []const u8) !Picture {
    const row_bytes = header.rowBytes();
    const window = try gpa.alloc(u8, @max(std.compress.flate.max_window_len, row_bytes + 1 + std.compress.flate.history_len));
    defer gpa.free(window);

    var source: std.Io.Reader = .fixed(squeezed);
    var inflate: std.compress.flate.Decompress = .init(&source, .zlib, window);

    const lines = try gpa.alloc(u8, row_bytes * 2);
    defer gpa.free(lines);
    @memset(lines, 0);
    var above = lines[0..row_bytes];
    var line = lines[row_bytes..];

    const picture: Picture = try .init(gpa, header.width, header.height);
    errdefer picture.free(gpa);

    for (0..header.height) |y| {
        const filter = inflate.reader.takeByte() catch return error.BrokenPng;
        inflate.reader.readSliceAll(line) catch return error.BrokenPng;
        try undoFilter(filter, line, above, header.pixelBytes());

        const row = picture.pixels[y * header.width ..][0..header.width];
        for (row, 0..) |*pixel, x| pixel.* = try pixelAt(header, palette, line, x);
        std.mem.swap([]u8, &above, &line);
    }
    return picture;
}

/// Every row is stored as its difference from what is left of it, above it, or both.
fn undoFilter(filter: u8, line: []u8, above: []const u8, pixel_bytes: usize) !void {
    switch (filter) {
        0 => {},
        1 => for (line[pixel_bytes..], line[0 .. line.len - pixel_bytes]) |*byte, left| {
            byte.* +%= left;
        },
        2 => for (line, above) |*byte, up| {
            byte.* +%= up;
        },
        3 => for (line, above, 0..) |*byte, up, i| {
            const left: u16 = if (i >= pixel_bytes) line[i - pixel_bytes] else 0;
            byte.* +%= @intCast((left + up) / 2);
        },
        4 => for (line, above, 0..) |*byte, up, i| {
            const left = if (i >= pixel_bytes) line[i - pixel_bytes] else 0;
            const corner = if (i >= pixel_bytes) above[i - pixel_bytes] else 0;
            byte.* +%= paeth(left, up, corner);
        },
        else => return error.BrokenPng,
    }
}

/// Whichever of the three is nearest to `left + up - corner`.
fn paeth(left: u8, up: u8, corner: u8) u8 {
    const guess = @as(i16, left) + up - corner;
    const from_left = @abs(guess - left);
    const from_up = @abs(guess - up);
    const from_corner = @abs(guess - corner);

    if (from_left <= from_up and from_left <= from_corner) return left;
    return if (from_up <= from_corner) up else corner;
}

fn pixelAt(header: Header, palette: Palette, line: []const u8, x: usize) ![4]u8 {
    const first = x * header.channels();
    const one = sample(header, line, first);
    return switch (header.kind) {
        .palette => palette.at(one),
        .gray => gray: {
            const v = one * fullRange(header.bits);
            break :gray .{ v, v, v, 255 };
        },
        .gray_alpha => .{ one, one, one, sample(header, line, first + 1) },
        .color => .{ one, sample(header, line, first + 1), sample(header, line, first + 2), 255 },
        .color_alpha => .{ one, sample(header, line, first + 1), sample(header, line, first + 2), sample(header, line, first + 3) },
    };
}

fn sample(header: Header, line: []const u8, index: usize) u8 {
    if (header.bits == 16) return line[index * 2];
    if (header.bits == 8) return line[index];

    const per_byte = 8 / header.bits;
    const shift: u3 = @intCast((per_byte - 1 - index % per_byte) * header.bits);
    const mask = (@as(u8, 1) << @intCast(header.bits)) - 1;
    return line[index / per_byte] >> shift & mask;
}

/// What turns the largest number of so many bits into 255.
fn fullRange(bits: u8) u8 {
    return switch (bits) {
        1 => 255,
        2 => 85,
        4 => 17,
        else => 1,
    };
}

/// Without compressing: these files are for looking at once.
pub fn write(gpa: std.mem.Allocator, io: std.Io, path: []const u8, rgba: []const u8, width: u32, height: u32) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(gpa);
    try data.appendSlice(gpa, &.{ 0x78, 0x01 });
    const line = @as(usize, width) * 3 + 1;
    const raw = try gpa.alloc(u8, line * height);
    defer gpa.free(raw);
    for (0..height) |y| {
        raw[y * line] = 0;
        for (0..width) |x| @memcpy(raw[y * line + 1 + x * 3 ..][0..3], rgba[(y * width + x) * 4 ..][0..3]);
    }
    var at: usize = 0;
    while (at < raw.len) {
        const n: u16 = @intCast(@min(65535, raw.len - at));
        try data.append(gpa, @intFromBool(at + n == raw.len));
        try data.appendSlice(gpa, std.mem.asBytes(&std.mem.nativeToLittle(u16, n)));
        try data.appendSlice(gpa, std.mem.asBytes(&std.mem.nativeToLittle(u16, ~n)));
        try data.appendSlice(gpa, raw[at..][0..n]);
        at += n;
    }
    try data.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Adler32.hash(raw))));

    try begin(gpa, &out, width, height);
    try chunk(gpa, &out, "IDAT", data.items);
    try chunk(gpa, &out, "IEND", "");
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}
fn chunk(gpa: std.mem.Allocator, out: *std.ArrayList(u8), name: *const [4]u8, data: []const u8) !void {
    try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, @intCast(data.len))));
    const from = out.items.len;
    try out.appendSlice(gpa, name);
    try out.appendSlice(gpa, data);
    try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Crc32.hash(out.items[from..]))));
}

/// A small file without alpha, for keeping.
pub fn deflated(gpa: std.mem.Allocator, pixels: []const [3]u8, width: usize) ![]const u8 {
    const flate = std.compress.flate;
    var packed_rows: std.Io.Writer.Allocating = try .initCapacity(gpa, pixels.len);
    defer packed_rows.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);

    var compress: flate.Compress = try .init(&packed_rows.writer, window, .zlib, .default);
    for (0..pixels.len / width) |y| {
        const as_it_is = 0;
        try compress.writer.writeByte(as_it_is);
        try compress.writer.writeAll(std.mem.sliceAsBytes(pixels[y * width ..][0..width]));
    }
    try compress.finish();

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try begin(gpa, &out, width, pixels.len / width);
    try chunk(gpa, &out, "IDAT", packed_rows.written());
    try chunk(gpa, &out, "IEND", "");
    return out.toOwnedSlice(gpa);
}

fn begin(gpa: std.mem.Allocator, out: *std.ArrayList(u8), width: usize, height: usize) !void {
    var head: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, @backingInt(Kind.color), 0, 0, 0 };
    std.mem.writeInt(u32, head[0..4], @intCast(width), .big);
    std.mem.writeInt(u32, head[4..8], @intCast(height), .big);
    try out.appendSlice(gpa, signature);
    try chunk(gpa, out, "IHDR", &head);
}
