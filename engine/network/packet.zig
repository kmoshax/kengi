//! What is in a packet: numbers in a fixed order.
const std = @import("std");
const Input = @import("input").Input;

/// The first bytes of every packet.
const magic = 0x31474e4b;
/// Small enough to cross every network in one piece.
pub const size = 1200;
/// Room for a packet and a little more, so that writing never has to look whether it fits.
pub const most = size + 64;
/// What a snapshot carries in each packet, after its own numbers.
pub const room = size - 44;

pub const difference = @import("difference.zig").difference;
pub const apply = @import("difference.zig").apply;

pub const Kind = enum(u8) { hello, welcome, refused, input, snapshot, bye, changes };

pub const Writer = struct {
    buffer: [most]u8 = undefined,
    len: usize = 0,

    pub fn start(kind: Kind) Writer {
        var writer: Writer = .{};
        writer.put(u32, magic);
        writer.put(u8, @backingInt(kind));
        return writer;
    }

    pub fn put(self: *Writer, comptime T: type, value: T) void {
        std.mem.writeInt(T, self.buffer[self.len..][0..@sizeOf(T)], value, .little);
        self.len += @sizeOf(T);
    }

    pub fn bytes(self: *Writer, data: []const u8) void {
        @memcpy(self.buffer[self.len..][0..data.len], data);
        self.len += data.len;
    }

    pub fn done(self: *const Writer) []const u8 {
        return self.buffer[0..self.len];
    }
};

pub const Reader = struct {
    data: []const u8,
    at: usize = 0,

    pub fn take(self: *Reader, comptime T: type) !T {
        if (self.data.len - self.at < @sizeOf(T)) return error.BadPacket;
        defer self.at += @sizeOf(T);
        return std.mem.readInt(T, self.data[self.at..][0..@sizeOf(T)], .little);
    }

    pub fn rest(self: *Reader) []const u8 {
        return self.data[self.at..];
    }

    pub fn open(data: []const u8) !struct { Kind, Reader } {
        var reader: Reader = .{ .data = data };
        if (try reader.take(u32) != magic) return error.BadPacket;
        const kind = std.enums.fromInt(Kind, try reader.take(u8)) orelse return error.BadPacket;
        return .{ kind, reader };
    }
};

pub fn putInput(writer: *Writer, input: Input) void {
    for (input.move) |amount| writer.put(i8, @intFromFloat(std.math.clamp(amount, -1, 1) * 127));
    writer.put(u32, @bitCast(input.yaw));
    writer.put(u32, @bitCast(input.pitch));
    writer.put(u16, @intCast(input.buttons));
    writer.put(u8, @intFromFloat(std.math.clamp(input.pick, 0, 8)));
    writer.put(u32, input.seen);
}

pub fn takeInput(reader: *Reader) !Input {
    var input: Input = .{};
    for (&input.move) |*amount| amount.* = @max(-1, @as(f32, @floatFromInt(try reader.take(i8))) / 127);
    input.yaw = @bitCast(try reader.take(u32));
    input.pitch = @bitCast(try reader.take(u32));
    if (!std.math.isFinite(input.yaw) or !std.math.isFinite(input.pitch) or @abs(input.yaw) > 1e6) return error.BadPacket;

    input.buttons = try reader.take(u16);
    input.pick = @floatFromInt(@min(8, try reader.take(u8)));
    input.seen = try reader.take(u32);
    return input;
}

/// The exact values the server will use, so that prediction does not differ by rounding.
pub fn asSent(input: Input) Input {
    var writer: Writer = .{};
    putInput(&writer, input);
    var reader: Reader = .{ .data = writer.done() };
    return takeInput(&reader) catch .{};
}
