const std = @import("std");
const process = @import("process.zig");
const values = @import("values.zig");

/// `[T]`
pub fn List(comptime Item: type) type {
    return struct {
        items: []Item = &.{},
        /// More than there are items, when it has grown.
        capacity: usize = 0,

        const Self = @This();
        pub const is_list = true;

        pub fn of(items: []const Item) Self {
            if (@inComptime()) {
                const fixed = items[0..items.len].*;
                return view(&fixed);
            }
            const kept = process.space(Item, items.len);
            @memcpy(kept, items);
            return .{ .items = kept, .capacity = kept.len };
        }

        /// Shares the items. Whoever keeps it makes a copy first.
        pub fn view(items: []const Item) Self {
            return .{ .items = @constCast(items), .capacity = items.len };
        }

        pub fn count(self: Self) i64 {
            return @intCast(self.items.len);
        }

        pub fn append(self: *Self, item: Item) void {
            const length = self.items.len;
            if (length == self.capacity) self.grow();
            self.items.len = length + 1;
            self.items[length] = item;
        }

        fn grow(self: *Self) void {
            const larger = process.space(Item, @max(8, self.capacity * 2));
            @memcpy(larger[0..self.items.len], self.items);
            self.* = .{ .items = larger[0..self.items.len], .capacity = larger.len };
        }

        pub fn removeLast(self: *Self) ?Item {
            if (self.items.len == 0) return null;
            const last = self.items[self.items.len - 1];
            self.items.len -= 1;
            return last;
        }

        pub fn contains(self: Self, wanted: Item) bool {
            for (self.items) |item| if (values.equal(item, wanted)) return true;
            return false;
        }

        pub fn sorted(self: Self, order: anytype, by: anytype) Self {
            const Key = @TypeOf(by).Gives;
            const keys = process.space(Key, self.items.len);
            for (self.items, keys) |item, *key| key.* = by.run(.{item});

            const result = process.space(Item, self.items.len);
            for (placesInOrder(Key, keys, order == .descending), result) |from, *to| to.* = values.copy(self.items[from]);
            return .{ .items = result, .capacity = result.len };
        }
    };
}

/// Where each one comes from. The same keys keep their order.
pub fn placesInOrder(comptime Key: type, keys: []const Key, largest_first: bool) []const usize {
    const places = process.space(usize, keys.len);
    for (places, 0..) |*place, i| place.* = i;

    const Sorting = struct {
        keys: []const Key,
        largest_first: bool,

        fn comesFirst(self: @This(), one: usize, other: usize) bool {
            if (self.largest_first) return values.before(self.keys[other], self.keys[one]);
            return values.before(self.keys[one], self.keys[other]);
        }
    };
    std.mem.sort(usize, places, Sorting{ .keys = keys, .largest_first = largest_first }, Sorting.comesFirst);
    return places;
}
