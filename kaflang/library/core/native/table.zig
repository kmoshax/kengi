//! What a map is made of: its keys and values in the order in which they came, and an index that finds them. What goes leaves a hole, and
//! holes are only closed all at once, so removing takes no longer in a large map. (Raymond Hettinger 2012, "More compact dictionaries with
//! faster iteration", for Python.)
const std = @import("std");
const crash = @import("crash.zig").crash;
const process = @import("process.zig");
const equal = @import("values.zig").equal;
const hashOf = @import("values.zig").hash;

/// So few are looked through one after another, without an index.
const few = 8;
/// The hash of a hole. No key has it.
const gone = 0;

/// Everything lies in one piece of memory, which begins with this. It is only somewhere else after `grown`.
pub fn Table(comptime Key: type, comptime Value: type) type {
    return struct {
        hashes: [*]u32,
        keys: [*]Key,
        values: [*]Value,
        index: Index,
        capacity: u32,
        /// The first that is there, and the end behind the last one.
        from: u32 = 0,
        to: u32 = 0,
        /// Between these two.
        holes: u32 = 0,

        const Self = @This();

        pub fn empty(wanted: usize) *Self {
            const capacity = capacityFor(wanted);
            const parts: Parts = .of(capacity);
            const memory = process.bytes(parts.end, alignment);
            const self: *Self = @ptrCast(@alignCast(memory));
            self.* = .{
                .hashes = @ptrCast(@alignCast(memory + parts.hashes)),
                .keys = @ptrCast(@alignCast(memory + parts.keys)),
                .values = @ptrCast(@alignCast(memory + parts.values)),
                .index = .{ .slots = @as([*]Slot, @ptrCast(@alignCast(memory + parts.slots)))[0..Index.sizeFor(capacity)] },
                .capacity = @intCast(capacity),
            };
            self.index.clear();
            return self;
        }

        /// Only the table. What is in it belongs to somebody else by now, or has been given back.
        pub fn giveBack(self: *Self) void {
            const memory: [*]u8 = @ptrCast(self);
            process.giveBytesBack(memory[0..Parts.of(self.capacity).end], alignment);
        }

        const alignment: std.mem.Alignment = .fromByteUnits(@max(@alignOf(Self), @alignOf(Key), @alignOf(Value), @alignOf(Slot)));

        /// Where each part begins.
        const Parts = struct {
            slots: usize,
            values: usize,
            keys: usize,
            hashes: usize,
            end: usize,

            fn of(capacity: usize) Parts {
                const slots = std.mem.alignForward(usize, @sizeOf(Self), @alignOf(Slot));
                const values = std.mem.alignForward(usize, slots + Index.sizeFor(capacity) * @sizeOf(Slot), @alignOf(Value));
                const keys = std.mem.alignForward(usize, values + capacity * @sizeOf(Value), @alignOf(Key));
                const hashes = std.mem.alignForward(usize, keys + capacity * @sizeOf(Key), @alignOf(u32));
                return .{ .slots = slots, .values = values, .keys = keys, .hashes = hashes, .end = hashes + capacity * @sizeOf(u32) };
            }
        };

        pub fn count(self: *const Self) usize {
            return self.to - self.from - self.holes;
        }

        pub fn keySlice(self: *Self) []Key {
            if (self.holes > 0) self.close();
            return self.keys[self.from..self.to];
        }

        pub fn valueSlice(self: *Self) []Value {
            if (self.holes > 0) self.close();
            return self.values[self.from..self.to];
        }

        pub fn find(self: *const Self, key: Key) ?usize {
            return self.findHashed(key, shortHash(key));
        }

        fn findHashed(self: *const Self, key: Key, hash: u32) ?usize {
            if (self.index.slots.len == 0) {
                for (self.hashes[self.from..self.to], self.from..) |known, place| {
                    if (known == hash and equal(self.keys[place], key)) return place;
                }
                return null;
            }
            var at = self.index.start(hash);
            while (true) : (at = self.index.after(at)) {
                const slot = self.index.slots[at];
                if (slot.place == Slot.none) return null;
                if (slot.hash == hash and equal(self.keys[slot.place], key)) return slot.place;
            }
        }

        fn shortHash(key: Key) u32 {
            return @max(gone + 1, @as(u32, @truncate(hashOf(key))));
        }

        pub const Found = struct { place: usize, is_new: bool };

        /// Whoever asks puts the key and the value there when it is new.
        pub fn findOrAdd(self: **Self, key: Key) Found {
            const hash = shortHash(key);
            if (self.*.findHashed(key, hash)) |place| return .{ .place = place, .is_new = false };
            if (self.*.to == self.*.capacity) self.* = self.*.withRoom();
            return .{ .place = self.*.add(hash), .is_new = true };
        }

        fn add(self: *Self, hash: u32) usize {
            const place = self.to;
            self.to += 1;
            self.hashes[place] = hash;
            self.index.add(.{ .hash = hash, .place = place });
            return place;
        }

        /// The key and the value there belong to whoever asked from now on.
        pub fn remove(self: *Self, place: usize) void {
            self.index.remove(self.hashes[place], @intCast(place));
            self.hashes[place] = gone;
            self.holes += 1;

            // At either end it leaves no hole.
            while (self.holes > 0 and self.hashes[self.from] == gone) : (self.from += 1) self.holes -= 1;
            while (self.holes > 0 and self.hashes[self.to - 1] == gone) : (self.to -= 1) self.holes -= 1;
        }

        fn withRoom(self: *Self) *Self {
            // Closing the holes takes as long as making it larger, so it has to be worth it.
            if (self.count() > self.capacity / 4 * 3) return self.grown();
            self.close();
            return self;
        }

        fn grown(self: *Self) *Self {
            const larger: *Self = .empty(@as(usize, self.capacity) + 1);
            self.moveTo(larger);
            self.giveBack();
            return larger;
        }

        /// Also behind the back of those who only look at the map, because nobody notices, and all of them share this table. Only the thread
        /// that runs kaflang looks at maps.
        fn close(self: *Self) void {
            self.index.clear();
            self.moveTo(self);
        }

        fn moveTo(self: *Self, other: *Self) void {
            const from, const to = .{ self.from, self.to };
            other.from = 0;
            other.to = 0;
            other.holes = 0;
            for (from..to) |old| {
                const hash = self.hashes[old];
                if (hash == gone) continue;
                const key, const value = .{ self.keys[old], self.values[old] };
                const new = other.add(hash);
                other.keys[new] = key;
                other.values[new] = value;
            }
        }

        /// The same keys and values. Whoever asked copies what they own.
        pub fn copied(self: *Self) *Self {
            const other: *Self = .empty(self.count());
            self.moveTo(other);
            return other;
        }
    };
}

fn capacityFor(wanted: usize) usize {
    if (wanted <= few / 2) return few / 2;
    if (wanted <= few) return few;
    const slots = std.math.ceilPowerOfTwoAssert(usize, (wanted * 4 + 2) / 3);
    if (slots > 1 << 31) crash("a map cannot hold so many");
    return slots / 4 * 3;
}

/// Where a key is. Most others are told apart by the hash, without looking at them.
const Slot = packed struct(u64) {
    hash: u32,
    place: u32,

    const none = std.math.maxInt(u32);
};

/// Goes from where a hash belongs to the next free place. At least one in four is free.
const Index = struct {
    slots: []Slot,

    fn sizeFor(capacity: usize) usize {
        return if (capacity <= few) 0 else capacity / 3 * 4;
    }

    fn clear(self: Index) void {
        @memset(self.slots, .{ .hash = 0, .place = Slot.none });
    }

    fn start(self: Index, hash: u32) usize {
        return hash & (self.slots.len - 1);
    }

    fn after(self: Index, at: usize) usize {
        return (at + 1) & (self.slots.len - 1);
    }

    fn add(self: Index, slot: Slot) void {
        if (self.slots.len == 0) return;
        var at = self.start(slot.hash);
        while (self.slots[at].place != Slot.none) at = self.after(at);
        self.slots[at] = slot;
    }

    /// Those behind it move up, so that nobody who looks for them ends at a free place before. (Knuth, "Sorting and Searching", 6.4 R)
    fn remove(self: Index, hash: u32, place: u32) void {
        if (self.slots.len == 0) return;
        var free = self.start(hash);
        while (self.slots[free].place != place) free = self.after(free);

        var at = self.after(free);
        while (self.slots[at].place != Slot.none) : (at = self.after(at)) {
            const from_start = (at -% self.start(self.slots[at].hash)) & (self.slots.len - 1);
            const from_free = (at -% free) & (self.slots.len - 1);
            if (from_start < from_free) continue;
            self.slots[free] = self.slots[at];
            free = at;
        }
        self.slots[free].place = Slot.none;
    }
};
