const std = @import("std");

pub const most_bytes = 8 * 1024 * 1024;
pub const most_changes = 256 * 1024;

pub const Change = extern struct { at: u32, now: u8, before: u8, unused: u16 = 0 };

/// Many bytes of which only a few change at a time. They are too many for a snapshot, so every change is written down, and
/// other computers get the changes in the same order.
pub const Ledger = extern struct {
    size: u32,
    change_count: u32,
    /// Goes up when all bytes may have changed at once.
    version: u32,
    /// Of the bytes before the first change. The same on every computer that made the same ones.
    hash: u64,
    changes: [most_changes]Change,
    bytes: [most_bytes]u8,

    /// Gives `size` zeros to fill. Call `finish` when they are filled.
    pub fn start(self: *Ledger, size: usize) []u8 {
        self.size = @intCast(size);
        const bytes = self.bytes[0..size];
        @memset(bytes, 0);
        return bytes;
    }

    pub fn finish(self: *Ledger) void {
        self.change_count = 0;
        self.hash = std.hash.Wyhash.hash(0, self.bytes[0..self.size]);
        self.version += 1;
    }

    pub fn set(self: *Ledger, at: u32, now: u8) error{Full}!void {
        if (at >= self.size or self.bytes[at] == now) return;
        if (self.change_count == most_changes) return error.Full;

        self.changes[self.change_count] = .{ .at = at, .now = now, .before = self.bytes[at] };
        self.bytes[at] = now;
        @atomicStore(u32, &self.change_count, self.change_count + 1, .release);
    }

    /// Goes back to when there were only `change_count` changes.
    pub fn undo(self: *Ledger, change_count: u32) void {
        if (self.change_count <= change_count) return;
        while (self.change_count > change_count) {
            self.change_count -= 1;
            const change = self.changes[self.change_count];
            self.bytes[change.at] = change.before;
        }
        self.version += 1;
    }
};
