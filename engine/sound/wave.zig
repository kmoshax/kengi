//! Reads and writes `.wav` files.
const std = @import("std");
const rate = @import("units.zig").rate;
const Dir = std.Io.Dir;

/// One channel, with this many samples in a second.
pub const Recording = struct { samples: []f32, rate: u32 };

const Format = struct {
    is_float: bool,
    channels: usize,
    rate: u32,
    bytes: usize,

    fn read(body: []const u8) !Format {
        if (body.len < 16) return error.BadWave;
        const kind = std.mem.readInt(u16, body[0..2], .little);
        const bits = std.mem.readInt(u16, body[14..16], .little);
        const format: Format = .{
            .is_float = kind == 3,
            .channels = std.mem.readInt(u16, body[2..4], .little),
            .rate = std.mem.readInt(u32, body[4..8], .little),
            .bytes = bits / 8,
        };
        const is_known = if (format.is_float) bits == 32 else kind == 1 and (bits == 8 or bits == 16 or bits == 24);
        if (!is_known or format.channels == 0 or format.rate == 0) return error.UnknownWave;
        return format;
    }

    fn sample(self: Format, bytes: []const u8) f32 {
        if (self.is_float) return @bitCast(std.mem.readInt(u32, bytes[0..4], .little));
        return switch (self.bytes) {
            1 => (@as(f32, @floatFromInt(bytes[0])) - 128) / 128,
            2 => @as(f32, @floatFromInt(std.mem.readInt(i16, bytes[0..2], .little))) / 32768,
            else => @as(f32, @floatFromInt(std.mem.readInt(i24, bytes[0..3], .little))) / 8388608,
        };
    }
};

pub fn read(gpa: std.mem.Allocator, file: []const u8) !Recording {
    if (file.len < 12 or !std.mem.eql(u8, file[0..4], "RIFF") or !std.mem.eql(u8, file[8..12], "WAVE")) return error.BadWave;

    var format: ?Format = null;
    var rest = file[12..];
    while (rest.len >= 8) {
        const name = rest[0..4];
        const length = @min(std.mem.readInt(u32, rest[4..8], .little), rest.len - 8);
        const body = rest[8..][0..length];
        if (std.mem.eql(u8, name, "fmt ")) format = try .read(body);
        if (std.mem.eql(u8, name, "data")) return .{ .samples = try mixDown(gpa, format orelse return error.BadWave, body), .rate = format.?.rate };
        rest = rest[@min(8 + length + length % 2, rest.len)..];
    }
    return error.BadWave;
}

fn mixDown(gpa: std.mem.Allocator, format: Format, body: []const u8) ![]f32 {
    const wide = format.channels * format.bytes;
    const samples = try gpa.alloc(f32, body.len / wide);
    for (samples, 0..) |*sample, number| {
        var sum: f32 = 0;
        for (0..format.channels) |channel| sum += format.sample(body[number * wide + channel * format.bytes ..]);
        sample.* = sum / @as(f32, @floatFromInt(format.channels));
    }
    return samples;
}

/// For two ears, with 16 bits.
pub fn write(gpa: std.mem.Allocator, io: std.Io, path: []const u8, heard: []const [2]f32) !void {
    const frame = 4;
    const size: u32 = @intCast(heard.len * frame);
    const file = try gpa.alloc(u8, 44 + size);
    defer gpa.free(file);

    var out: std.Io.Writer = .fixed(file);
    try out.writeAll("RIFF");
    try out.writeInt(u32, 36 + size, .little);
    try out.writeAll("WAVEfmt ");
    try out.writeInt(u32, 16, .little);
    try out.writeInt(u16, 1, .little);
    try out.writeInt(u16, 2, .little);
    try out.writeInt(u32, rate, .little);
    try out.writeInt(u32, rate * frame, .little);
    try out.writeInt(u16, frame, .little);
    try out.writeInt(u16, 16, .little);
    try out.writeAll("data");
    try out.writeInt(u32, size, .little);
    for (heard) |both| for (both) |ear| {
        const whole = std.math.clamp(ear, -1, 1) * std.math.maxInt(i16);
        try out.writeInt(i16, @intFromFloat(@round(whole)), .little);
    };
    try Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.buffered() });
}
