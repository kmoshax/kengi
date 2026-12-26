//! What is in a packet: numbers in a fixed order.
const std = @import("std");
const math = @import("math");
const Input = @import("input").Input;
const Key = @import("input").Key;
const most_said = @import("input").most_said;

/// The first bytes of every packet.
const magic = 0x31474e4b;
/// Small enough to cross every network in one piece.
pub const size = 1200;
/// Room for a packet and a little more, so that writing never has to look whether it fits.
pub const most = size + 64;
/// So much of a message about the world fits into one packet.
pub const room = size - Heading.size;
/// A row that is larger than a packet takes several.
pub const max_parts = 255;
/// So many changes of the ledger fit into one packet.
pub const changes_in_one = (size - 32) / @sizeOf(u64);

pub const Kind = enum(u8) { hello, welcome, refused, input, world, bye, changes, moved };

/// What stands above a message about the world, in each of its packets.
pub const Heading = struct {
    /// Another one for each match and each build of the game. What is left from others means nothing here.
    stamp: u32,
    number: u32,
    part: u8,
    part_count: u8,
    tick: u32,
    /// The last input of the player that the server has used, and how many more it has.
    used_input: u32,
    in_line: u8,
    /// 1 once the player has everything that was there when they came.
    knows_all: u8,

    const info = @typeInfo(Heading).@"struct";
    const size = @sizeOf(u32) + @sizeOf(Kind) + total: {
        var total = 0;
        for (info.field_types) |T| total += @sizeOf(T);
        break :total total;
    };

    pub fn write(self: Heading) Writer {
        var writer: Writer = .start(.world);
        inline for (info.field_names, info.field_types) |name, T| writer.put(T, @field(self, name));
        return writer;
    }

    pub fn read(reader: *Reader) !Heading {
        var heading: Heading = undefined;
        inline for (info.field_names, info.field_types) |name, T| @field(heading, name) = try reader.take(T);
        return heading;
    }
};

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
    writer.put(u32, @bitCast(input.yaw));
    writer.put(u32, @bitCast(input.pitch));
    for (input.left_stick ++ input.right_stick) |part| writer.put(i8, @intFromFloat(math.clamp(part, -1, 1) * 127));
    for (input.pointer) |part| writer.put(i16, @intFromFloat(math.clamp(part, -4, 4) * 8191));
    writer.put(i8, input.wheel);
    writer.put(u32, input.seen);

    writer.put(u8, input.keys.count());
    for (std.enums.values(Key)) |key| if (input.keys.has(key)) writer.put(u8, @backingInt(key));

    const said = input.said.all();
    writer.put(u8, @intCast(said.len));
    if (said.len > 0) writer.put(u32, input.said.meaning);
    for (said) |number| writer.put(i64, number);
}

pub fn takeInput(reader: *Reader) !Input {
    var input: Input = .{ .yaw = @bitCast(try reader.take(u32)), .pitch = @bitCast(try reader.take(u32)) };
    if (!std.math.isFinite(input.yaw) or !std.math.isFinite(input.pitch) or @abs(input.yaw) > 1e6) return error.BadPacket;
    for ([_]*[2]f32{ &input.left_stick, &input.right_stick }) |stick| {
        for (stick) |*part| part.* = @max(-1, @as(f32, @floatFromInt(try reader.take(i8))) / 127);
    }
    for (&input.pointer) |*part| part.* = @as(f32, @floatFromInt(try reader.take(i16))) / 8191;
    input.wheel = try reader.take(i8);
    input.seen = try reader.take(u32);

    for (0..try reader.take(u8)) |_| input.keys.add(std.enums.fromInt(Key, try reader.take(u8)) orelse return error.BadPacket);

    input.said.count = try reader.take(u8);
    if (input.said.count > most_said) return error.BadPacket;
    if (input.said.count > 0) input.said.meaning = try reader.take(u32);
    for (input.said.numbers[0..input.said.count]) |*number| number.* = try reader.take(i64);
    return input;
}

/// The exact values the server will use, so that prediction does not differ by rounding.
pub fn asSent(input: Input) Input {
    var writer: Writer = .{};
    putInput(&writer, input);
    var reader: Reader = .{ .data = writer.done() };
    return takeInput(&reader) catch .{};
}
