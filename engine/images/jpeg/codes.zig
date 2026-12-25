const std = @import("std");
const Bits = @import("bits.zig").Bits;

const longest = 16;
/// Codes up to this long are looked up at once.
const quick_bits = 9;

/// Which bits stand for which byte. What comes often has a short code (Huffman).
pub const Codes = struct {
    bytes: [256]u8,
    quick: [1 << quick_bits]Quick,
    /// The first code of each length, and where its byte is.
    first: [longest + 1]u32,
    place: [longest + 1]u32,
    /// Where codes of each length end, as if they were 16 bits long.
    end: [longest + 1]u32,

    /// Length 0 means that the code is longer.
    const Quick = struct { length: u8 = 0, byte: u8 = 0 };

    /// Also gives how many bytes the table took.
    pub fn read(from: []const u8) !struct { Codes, usize } {
        if (from.len < longest) return error.BrokenJpeg;
        const counts = from[0..longest];

        var self: Codes = .{ .bytes = @splat(0), .quick = @splat(.{}), .first = @splat(0), .place = @splat(0), .end = @splat(0) };
        var code: u32 = 0;
        var used: u32 = 0;
        for (counts, 1..) |count, length| {
            self.first[length] = code;
            self.place[length] = used;
            code += count;
            used += count;
            const is_too_many = code > @as(u32, 1) << @intCast(length) or used > self.bytes.len;
            if (is_too_many) return error.BrokenJpeg;
            self.end[length] = code << @intCast(longest - length);
            code <<= 1;
        }
        if (from.len < longest + used) return error.BrokenJpeg;

        @memcpy(self.bytes[0..used], from[longest..][0..used]);
        self.fillQuick(counts);
        return .{ self, longest + used };
    }

    fn fillQuick(self: *Codes, counts: *const [longest]u8) void {
        for (counts[0..quick_bits], 1..) |count, length| {
            const free_bits: u5 = @intCast(quick_bits - length);
            for (0..count) |i| {
                const first = (self.first[length] + i) << free_bits;
                @memset(self.quick[first..][0 .. @as(usize, 1) << free_bits], .{ .length = @intCast(length), .byte = self.bytes[self.place[length] + i] });
            }
        }
    }

    /// Afterwards there are still enough bits for the number that belongs to it.
    pub fn next(self: *const Codes, bits: *Bits) !u8 {
        if (bits.count < 32) bits.fill();
        const quick = self.quick[bits.peek(quick_bits)];
        if (quick.length > 0) {
            try bits.skip(@intCast(quick.length));
            return quick.byte;
        }

        const ahead = bits.peek(longest);
        for (quick_bits + 1..longest + 1) |length| {
            if (ahead >= self.end[length]) continue;
            try bits.skip(@intCast(length));
            const code = ahead >> @intCast(longest - length);
            return self.bytes[self.place[length] + code - self.first[length]];
        }
        return error.BrokenJpeg;
    }
};
