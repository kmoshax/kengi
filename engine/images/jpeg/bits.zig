const std = @import("std");

/// Reads the bits of one pass, the highest of each byte first.
pub const Bits = struct {
    bytes: []const u8,
    /// The next byte that was not taken yet.
    at: usize = 0,
    /// The next bits, from the highest on, and zeros after them.
    held: u64 = 0,
    count: u32 = 0,

    /// Takes as many bytes as there is room for. They end at the next mark.
    pub fn fill(self: *Bits) void {
        if (self.at + 8 <= self.bytes.len) {
            const ahead = std.mem.readInt(u64, self.bytes[self.at..][0..8], .big);
            if (!hasFullByte(ahead)) return self.takeWhole(ahead);
        }
        while (self.count <= 56 and self.at < self.bytes.len) {
            const byte = self.bytes[self.at];
            if (byte == 0xff) {
                const is_mark = self.at + 1 >= self.bytes.len or self.bytes[self.at + 1] != 0;
                if (is_mark) return;
                self.at += 1;
            }
            self.at += 1;
            self.held |= @as(u64, byte) << @intCast(56 - self.count);
            self.count += 8;
        }
    }

    /// Only a byte with all bits can be a mark or belong to one.
    fn hasFullByte(eight: u64) bool {
        const lowest_bits = 0x0101010101010101;
        const highest_bits = 0x8080808080808080;
        return (~eight -% lowest_bits) & eight & highest_bits != 0;
    }

    fn takeWhole(self: *Bits, ahead: u64) void {
        const room = (64 - self.count) / 8;
        if (room == 0) return;
        const unwanted: u6 = @intCast(64 - room * 8);
        self.held |= (ahead >> unwanted << unwanted) >> @intCast(self.count);
        self.count += room * 8;
        self.at += room;
    }

    /// Zeros where there is nothing left. Taking those is a mistake.
    pub fn peek(self: *const Bits, comptime amount: u6) u32 {
        return @intCast(self.held >> (64 - @as(u7, amount)));
    }

    pub fn skip(self: *Bits, amount: u5) !void {
        if (amount > self.count) return error.BrokenJpeg;
        self.held <<= amount;
        self.count -= amount;
    }

    pub fn take(self: *Bits, amount: u5) !u32 {
        if (amount == 0) return 0;
        const value: u32 = @intCast(self.held >> @intCast(64 - @as(u7, amount)));
        try self.skip(amount);
        return value;
    }

    pub fn takeOne(self: *Bits) !bool {
        if (self.count == 0) self.fill();
        return try self.take(1) == 1;
    }

    /// Goes on behind the next mark, which says that everything before it is over.
    pub fn restart(self: *Bits) !void {
        self.held = 0;
        self.count = 0;
        while (self.at + 1 < self.bytes.len) : (self.at += 1) {
            if (self.bytes[self.at] != 0xff) continue;
            switch (self.bytes[self.at + 1]) {
                0, 0xff => {},
                0xd0...0xd7 => {
                    self.at += 2;
                    return;
                },
                else => return error.BrokenJpeg,
            }
        }
        return error.BrokenJpeg;
    }

    pub fn unread(self: *const Bits) []const u8 {
        return self.bytes[self.at..];
    }
};
