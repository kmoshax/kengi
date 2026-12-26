const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");
const result = @import("result.zig");
const equal = @import("values.zig").equal;
const hashOf = @import("values.zig").hash;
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
                return @truncate(hashOf(key));
            }

            pub fn eql(_: Hashing, one: Key, other: Key, _: usize) bool {
                return equal(one, other);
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
            for (self.keySlice(), self.valueSlice()) |key, value| map.set(key, owning.copy(value));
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

        pub fn keySlice(self: Self) []const Key {
            return self.table.keys();
        }

        pub fn valueSlice(self: Self) []const Value {
            return self.table.values();
        }

        pub fn keys(self: Self) List(Key) {
            return .part(self.keySlice());
        }

        pub fn values(self: Self) List(Value) {
            return .part(self.valueSlice());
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

        pub fn sorted(self: Self, order: anytype, by: anytype) result.Through(List(Pair), @TypeOf(by)) {
            var pairs: List(Pair) = .empty(self.table.count());
            defer process.giveBack(Pair, pairs.items);
            for (self.keySlice(), self.valueSlice()) |key, value| pairs.append(.{ owning.lent(key), owning.lent(value) });
            return pairs.sorted(order, struct {
                by: @TypeOf(by),

                pub const Gives = @TypeOf(by).Gives;

                pub fn run(this: @This(), given: struct { Pair }) Gives {
                    return this.by.run(.{ given[0][0], given[0][1] });
                }
            }{ .by = by });
        }
    };
}
