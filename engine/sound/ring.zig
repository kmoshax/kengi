//! Hands things from one thread to one other. Nobody waits: a full ring takes nothing, and an empty one gives nothing.
const std = @import("std");
const Count = std.atomic.Value(u32);

pub fn Ring(comptime Item: type, comptime size: u32) type {
    comptime std.debug.assert(std.math.isPowerOfTwo(size));

    return struct {
        const Self = @This();

        /// How many were ever put in and taken out. Each is written by one of the two threads only.
        put_in: Count align(64) = .init(0),
        taken: Count align(64) = .init(0),
        items: [size]Item align(64) = undefined,

        /// The next free place, to be filled before `put`.
        pub fn free(self: *Self) ?*Item {
            const number = self.put_in.raw;
            if (number -% self.taken.load(.acquire) == size) return null;
            return &self.items[number % size];
        }

        pub fn put(self: *Self) void {
            self.put_in.store(self.put_in.raw +% 1, .release);
        }

        /// The oldest, to be read before `take`.
        pub fn oldest(self: *Self) ?*const Item {
            const number = self.taken.raw;
            if (number == self.put_in.load(.acquire)) return null;
            return &self.items[number % size];
        }

        pub fn take(self: *Self) void {
            self.taken.store(self.taken.raw +% 1, .release);
        }
    };
}
