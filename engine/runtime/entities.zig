//! Where entities are kept, and how one is pointed at.
const std = @import("std");

pub fn Id(comptime _: type) type {
    return extern struct {
        slot: u16 = none,
        version: u16 = 0,

        pub const none: u16 = 0xffff;

        pub fn eql(self: @This(), other: @This()) bool {
            return self.slot == other.slot and self.version == other.version;
        }
    };
}

/// A fixed number of places for one kind of entity. Ids outlive their entity safely: looking one up after the
/// entity is gone gives null instead of whatever took its place.
pub fn Pool(comptime T: type, comptime size: u16) type {
    return extern struct {
        const Self = @This();
        pub const Item = T;
        pub const capacity = size;

        items: [size]T,
        version: [size]u16,
        alive: [size]bool,

        pub fn get(self: *Self, id: Id(T)) ?*T {
            if (id.slot >= size or !self.alive[id.slot] or self.version[id.slot] != id.version) return null;
            return &self.items[id.slot];
        }

        pub fn idOf(self: *const Self, slot: usize) Id(T) {
            return .{ .slot = @intCast(slot), .version = self.version[slot] };
        }

        /// Returns null when every place is taken.
        pub fn spawn(self: *Self, value: T) ?Id(T) {
            const slot = std.mem.findScalar(bool, &self.alive, false) orelse return null;
            self.place(slot, value);
            return self.idOf(slot);
        }

        pub fn place(self: *Self, slot: usize, value: T) void {
            self.alive[slot] = true;
            self.version[slot] +%= 1;
            self.items[slot] = value;
        }

        pub fn remove(self: *Self, slot: usize) void {
            self.alive[slot] = false;
        }
    };
}

/// Events sent this tick. They are delivered after every update, in the order they were sent.
pub fn Queue(comptime T: type, comptime size: u16) type {
    return extern struct {
        const Self = @This();

        count: u32,
        lost: u32,
        items: [size]T,

        pub fn push(self: *Self, item: T) void {
            if (self.count == size) {
                self.lost += 1;
                return;
            }
            self.items[self.count] = item;
            self.count += 1;
        }
    };
}
