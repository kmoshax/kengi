//! Reads the numbers in a font file.
const std = @import("std");

/// A part of the file, from somewhere to its end. What lies outside reads as 0, so a broken font looks wrong but does no harm.
pub const Bytes = struct {
    all: []const u8 = &.{},

    pub fn byte(self: Bytes, at: usize) u8 {
        return if (at < self.all.len) self.all[at] else 0;
    }

    pub fn number(self: Bytes, at: usize) u16 {
        return @as(u16, self.byte(at)) << 8 | self.byte(at + 1);
    }

    pub fn signed(self: Bytes, at: usize) i16 {
        return @bitCast(self.number(at));
    }

    pub fn long(self: Bytes, at: usize) u32 {
        return @as(u32, self.number(at)) << 16 | self.number(at + 2);
    }

    pub fn from(self: Bytes, at: usize) Bytes {
        return .{ .all = self.all[@min(at, self.all.len)..] };
    }

    /// What the number at `at` points to, counted from the beginning of this part.
    pub fn follow(self: Bytes, at: usize) Bytes {
        return self.from(self.number(at));
    }

    pub fn followLong(self: Bytes, at: usize) Bytes {
        return self.from(self.long(at));
    }

    pub fn isEmpty(self: Bytes) bool {
        return self.all.len == 0;
    }
};
