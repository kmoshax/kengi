//! Who has taken how much memory.
const std = @import("std");

const most_owners = 32;

pub const Account = struct {
    entries: [most_owners]Entry = undefined,
    count: usize = 0,
    /// What belongs on the card, but found no place there.
    beside_the_card: u64 = 0,

    pub const Entry = struct { who: []const u8, bytes: u64 };

    pub fn add(self: *Account, who: []const u8, bytes: u64) void {
        self.of(who).bytes += bytes;
    }

    pub fn take(self: *Account, who: []const u8, bytes: u64) void {
        self.of(who).bytes -= bytes;
    }

    pub fn all(self: *const Account) []const Entry {
        return self.entries[0..self.count];
    }

    pub fn total(self: *const Account) u64 {
        var sum: u64 = 0;
        for (self.all()) |entry| sum += entry.bytes;
        return sum;
    }

    fn of(self: *Account, who: []const u8) *Entry {
        for (self.entries[0..self.count]) |*entry| if (std.mem.eql(u8, entry.who, who)) return entry;
        self.entries[self.count] = .{ .who = who, .bytes = 0 };
        self.count += 1;
        return &self.entries[self.count - 1];
    }
};
