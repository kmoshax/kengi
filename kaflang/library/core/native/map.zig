const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");
const values = @import("values.zig");
const List = @import("list.zig").List;

/// `[K: V]`, which goes through its keys in the order in which they came.
pub fn Map(comptime Key: type, comptime Value: type) type {
    return struct {
        table: Table = .empty,
        is_lent: bool = false,

        const Self = @This();
        const Pair = struct { Key, Value };
        const Table = std.array_hash_map.Custom(Key, Value, Hashing, true);
        pub const is_map = true;
        pub const Inside = Pair;

        const Hashing = struct {
            pub fn hash(_: Hashing, key: Key) u32 {
                return @truncate(values.hash(key));
            }

            pub fn eql(_: Hashing, one: Key, other: Key, _: usize) bool {
                return values.equal(one, other);
            }
        };

        /// The pairs belong to the map from now on.
        pub fn of(pairs: []const Pair) Self {
            var map: Self = .{};
            for (pairs) |pair| {
                const entry = map.entryFor(pair[0]);
                if (entry.found_existing) {
                    owning.discard(pair[0]);
                    owning.drop(entry.value_ptr);
                }
                entry.value_ptr.* = pair[1];
            }
            return map;
        }

        pub fn copied(self: Self) Self {
            if (self.table.count() > 0) process.noteCopy();
            var map: Self = .{};
            for (self.keys(), self.held()) |key, value| map.set(key, owning.copy(value));
            return map;
        }

        pub fn drop(self: *Self) void {
            if (self.is_lent) return;
            for (self.table.keys(), self.table.values()) |*key, *value| {
                owning.drop(key);
                owning.drop(value);
            }
            self.table.deinit(process.memory);
        }

        pub fn lent(self: Self) Self {
            return .{ .table = self.table, .is_lent = true };
        }

        pub fn settle(self: *Self) void {
            if (self.is_lent) self.* = self.copied();
        }

        pub fn keys(self: Self) []const Key {
            return self.table.keys();
        }

        pub fn held(self: Self) []const Value {
            return self.table.values();
        }

        pub fn count(self: Self) i64 {
            return @intCast(self.table.count());
        }

        pub fn get(self: Self, key: Key) ?Value {
            return self.table.get(key);
        }

        /// The value belongs to the map from now on, and the key is copied when it is new. Without a value the key goes.
        pub fn set(self: *Self, key: Key, value: ?Value) void {
            const present = value orelse return owning.discard(self.without(key));
            const entry = self.find(key);
            if (entry.found_existing) owning.drop(entry.value_ptr);
            entry.value_ptr.* = present;
        }

        /// Puts `usual` there when there is nothing yet.
        pub fn place(self: *Self, key: Key, usual: Value) *Value {
            const entry = self.find(key);
            if (entry.found_existing) owning.discard(usual) else entry.value_ptr.* = usual;
            return entry.value_ptr;
        }

        fn find(self: *Self, key: Key) Table.GetOrPutResult {
            const entry = self.entryFor(key);
            if (!entry.found_existing) entry.key_ptr.* = owning.copy(key);
            return entry;
        }

        fn entryFor(self: *Self, key: Key) Table.GetOrPutResult {
            return self.table.getOrPut(process.memory, key) catch @panic("there is no memory left");
        }

        pub fn remove(self: *Self, key: Key) ?Value {
            defer owning.discard(key);
            return self.without(key);
        }

        fn without(self: *Self, key: Key) ?Value {
            const old = self.table.fetchOrderedRemove(key) orelse return null;
            owning.discard(old.key);
            return old.value;
        }

        pub fn sorted(self: Self, order: anytype, by: anytype) List(Pair) {
            var sorted_by: List(@TypeOf(by).Gives) = .empty(self.table.count());
            defer sorted_by.drop();
            for (self.keys(), self.held()) |key, value| sorted_by.append(by.run(.{ key, value }));

            const places = sorted_by.placesInOrder(order == .descending);
            defer process.giveBack(usize, places);
            var result: List(Pair) = .empty(places.len);
            for (places) |from| result.append(.{ owning.lent(self.keys()[from]), owning.lent(self.held()[from]) });
            return result;
        }
    };
}
