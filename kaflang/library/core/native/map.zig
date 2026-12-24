const std = @import("std");
const process = @import("process.zig");
const values = @import("values.zig");
const List = @import("list.zig").List;
const placesInOrder = @import("list.zig").placesInOrder;

/// `[K: V]`, which goes through its keys in the order in which they came.
pub fn Map(comptime Key: type, comptime Value: type) type {
    return struct {
        table: Table = .empty,

        const Self = @This();
        const Table = std.array_hash_map.Custom(Key, Value, Hashing, true);
        pub const is_map = true;

        const Hashing = struct {
            pub fn hash(_: Hashing, key: Key) u32 {
                return @truncate(values.hash(key));
            }

            pub fn eql(_: Hashing, one: Key, other: Key, _: usize) bool {
                return values.equal(one, other);
            }
        };

        pub fn of(pairs: []const struct { Key, Value }) Self {
            var map: Self = .{};
            for (pairs) |pair| map.set(pair[0], pair[1]);
            return map;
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

        /// Without a value the key goes.
        pub fn set(self: *Self, key: Key, value: ?Value) void {
            const present = value orelse {
                _ = self.table.orderedRemove(key);
                return;
            };
            self.table.put(process.memory, key, present) catch @panic("there is no memory left");
        }

        /// Puts `usual` there when there is nothing yet.
        pub fn place(self: *Self, key: Key, usual: Value) *Value {
            const entry = self.table.getOrPut(process.memory, key) catch @panic("there is no memory left");
            if (!entry.found_existing) entry.value_ptr.* = usual;
            return entry.value_ptr;
        }

        pub fn remove(self: *Self, key: Key) ?Value {
            const old = self.table.fetchOrderedRemove(key) orelse return null;
            return old.value;
        }

        pub fn sorted(self: Self, order: anytype, by: anytype) List(struct { Key, Value }) {
            const Sorted = @TypeOf(by).Gives;
            const sorted_by = process.space(Sorted, self.table.count());
            for (self.keys(), self.held(), sorted_by) |key, value, *to| to.* = by.run(.{ key, value });

            const result = process.space(struct { Key, Value }, sorted_by.len);
            for (placesInOrder(Sorted, sorted_by, order == .descending), result) |from, *to| {
                to.* = .{ self.keys()[from], values.copy(self.held()[from]) };
            }
            return .{ .items = result, .capacity = result.len };
        }

        pub fn copied(self: Self) Self {
            var map: Self = .{};
            for (self.keys(), self.held()) |key, value| map.set(key, values.copy(value));
            return map;
        }
    };
}
