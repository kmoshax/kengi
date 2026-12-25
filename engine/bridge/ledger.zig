const std = @import("std");

/// A hundred players who change something every second need six hours for so many. What nobody wrote to takes no memory.
pub const most_changes = 2 * 1024 * 1024;

/// What is at place `at` now. What a place is, the library knows that writes here.
pub const Change = packed struct(u64) { at: u56, now: u8 };

/// What was changed in something that every computer can make for itself, but that is much too large to send. Every change is
/// written down, and other computers get the changes in the same order.
pub const Ledger = extern struct {
    change_count: u32,
    /// Of what was there before the first change. The same on every computer that made the same.
    hash: u64,
    changes: [most_changes]Change,

    pub fn start(self: *Ledger, hash: u64) void {
        self.change_count = 0;
        self.hash = hash;
    }

    pub fn add(self: *Ledger, change: Change) error{Full}!void {
        if (self.change_count == most_changes) return error.Full;
        self.changes[self.change_count] = change;
        @atomicStore(u32, &self.change_count, self.change_count + 1, .release);
    }

    /// Goes back to when there were only `change_count` changes.
    pub fn undo(self: *Ledger, change_count: u32) void {
        if (self.change_count <= change_count) return;
        self.change_count = change_count;
    }
};
