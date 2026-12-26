const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");
const result = @import("result.zig");
const List = @import("list.zig").List;
const Table = @import("table.zig").Table;

/// `[K: V]`, which goes through its keys in the order in which they came.
pub fn Map(comptime Key: type, comptime Value: type) type {
    return struct {
        /// Nothing while nothing was ever in there.
        table: ?*Known = null,
        is_lent: bool = false,

        const Self = @This();
        const Known = Table(Key, Value);
        const Pair = struct { Key, Value };
        pub const is_map = true;
        pub const Inside = Pair;

        /// The pairs belong to the map from now on.
        pub fn of(pairs: []const Pair) Self {
            var map: Self = .{};
            for (pairs) |pair| {
                const key, const value = pair;
                const found = map.findOrAdd(key);
                if (!found.is_new) {
                    owning.discard(key);
                    owning.drop(&map.table.?.values[found.place]);
                }
                if (found.is_new) map.table.?.keys[found.place] = key;
                map.table.?.values[found.place] = value;
            }
            return map;
        }

        pub fn copied(self: Self) Self {
            if (self.count() == 0) return .{};
            process.noteCopy();
            const table = self.table.?.copied();
            for (table.keySlice(), table.valueSlice()) |*key, *value| {
                key.* = owning.copy(key.*);
                value.* = owning.copy(value.*);
            }
            return .{ .table = table };
        }

        pub fn drop(self: *Self) void {
            if (self.is_lent) return;
            const table = self.table orelse return;
            if (comptime owning.holdsMemory(Pair)) for (table.keySlice(), table.valueSlice()) |*key, *value| {
                owning.drop(key);
                owning.drop(value);
            };
            table.giveBack();
        }

        pub fn lent(self: Self) Self {
            return .{ .table = self.table, .is_lent = true };
        }

        pub fn settle(self: *Self) void {
            if (self.is_lent) self.* = self.copied();
        }

        pub fn keySlice(self: Self) []const Key {
            return if (self.table) |table| table.keySlice() else &.{};
        }

        pub fn valueSlice(self: Self) []const Value {
            return if (self.table) |table| table.valueSlice() else &.{};
        }

        pub fn keys(self: Self) List(Key) {
            return .part(self.keySlice());
        }

        pub fn values(self: Self) List(Value) {
            return .part(self.valueSlice());
        }

        pub fn count(self: Self) i64 {
            return if (self.table) |table| @intCast(table.count()) else 0;
        }

        pub fn get(self: Self, key: Key) ?Value {
            const table = self.table orelse return null;
            return table.values[table.find(key) orelse return null];
        }

        pub fn known(self: *Self, key: Key) ?*Value {
            const table = self.table orelse return null;
            return &table.values[table.find(key) orelse return null];
        }

        /// The value belongs to the map from now on, and the key is copied when it is new. Without a value the key goes.
        pub fn set(self: *Self, key: Key, value: ?Value) void {
            const present = value orelse return owning.discard(self.without(key));
            const found = self.findOrAdd(key);
            const table = self.table.?;
            if (found.is_new) table.keys[found.place] = owning.copy(key) else owning.drop(&table.values[found.place]);
            table.values[found.place] = present;
        }

        /// Puts `usual` there when there is nothing yet.
        pub fn place(self: *Self, key: Key, usual: Value) *Value {
            const found = self.findOrAdd(key);
            const table = self.table.?;
            if (found.is_new) {
                table.keys[found.place] = owning.copy(key);
                table.values[found.place] = usual;
            } else owning.discard(usual);
            return &table.values[found.place];
        }

        fn findOrAdd(self: *Self, key: Key) Known.Found {
            if (self.table == null) self.table = .empty(0);
            return Known.findOrAdd(&self.table.?, key);
        }

        pub fn remove(self: *Self, key: Key) ?Value {
            defer owning.discard(key);
            return self.without(key);
        }

        fn without(self: *Self, key: Key) ?Value {
            const table = self.table orelse return null;
            const at = table.find(key) orelse return null;
            const old_key, const old_value = .{ table.keys[at], table.values[at] };
            table.remove(at);
            owning.discard(old_key);
            return old_value;
        }

        pub fn sorted(self: Self, order: anytype, by: anytype) result.Through(List(Pair), @TypeOf(by)) {
            var pairs: List(Pair) = .empty(self.keySlice().len);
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
