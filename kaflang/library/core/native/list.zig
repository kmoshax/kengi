const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");
const values = @import("values.zig");

/// `[T]`
pub fn List(comptime Item: type) type {
    return struct {
        items: []Item = &.{},
        /// How many items fit into the memory that belongs to this list. A list with items and no memory shows a part
        /// of something else.
        capacity: usize = 0,

        const Self = @This();
        pub const is_list = true;

        /// The items belong to the list from now on.
        pub fn of(items: []const Item) Self {
            if (@inComptime()) {
                const fixed = items[0..items.len].*;
                return part(&fixed);
            }
            const kept = process.space(Item, items.len);
            @memcpy(kept, items);
            return .{ .items = kept, .capacity = kept.len };
        }

        pub fn part(items: []const Item) Self {
            return .{ .items = @constCast(items) };
        }

        pub fn empty(capacity: usize) Self {
            return .{ .items = process.space(Item, capacity)[0..0], .capacity = capacity };
        }

        pub fn copied(self: Self) Self {
            const fresh: Self = .of(self.items);
            if (comptime owning.holdsMemory(Item)) for (fresh.items) |*item| {
                item.* = owning.copy(item.*);
            };
            return fresh;
        }

        pub fn drop(self: *Self) void {
            if (self.capacity == 0) return;
            if (comptime owning.holdsMemory(Item)) for (self.items) |*item| owning.drop(item);
            process.memory.free(self.items.ptr[0..self.capacity]);
        }

        pub fn lent(self: Self) Self {
            return .part(self.items);
        }

        pub fn settle(self: *Self) void {
            if (self.capacity == 0) {
                self.* = self.copied();
            } else if (comptime owning.holdsMemory(Item)) for (self.items) |*item| {
                item.* = owning.owned(item.*);
            };
        }

        /// An item that nobody needs in here any more. What only shows items cannot give them away.
        pub fn give(self: Self, item: *Item) Item {
            return if (self.capacity == 0) owning.lent(item.*) else owning.take(item);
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
            // Nothing takes no room.
            if (@sizeOf(Item) == 0) {
                self.capacity = std.math.maxInt(usize);
                return;
            }
            const before = self.items.ptr[0..self.capacity];
            const larger = process.memory.realloc(before, @max(8, self.capacity * 2)) catch @panic("there is no memory left");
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
            var keys: List(@TypeOf(by).Gives) = .empty(self.items.len);
            defer keys.drop();
            for (self.items) |item| keys.append(by.run(.{item}));

            const places = keys.placesInOrder(order == .descending);
            defer process.memory.free(places);
            var result: Self = .empty(self.items.len);
            for (places) |from| result.append(owning.lent(self.items[from]));
            return result;
        }

        /// Where each one comes from. The same ones keep their order.
        pub fn placesInOrder(self: Self, largest_first: bool) []const usize {
            const places = process.space(usize, self.items.len);
            for (places, 0..) |*to, i| to.* = i;

            const Sorting = struct {
                items: []const Item,
                largest_first: bool,

                fn comesFirst(sorting: @This(), one: usize, other: usize) bool {
                    const first, const second = if (sorting.largest_first) .{ other, one } else .{ one, other };
                    return values.before(sorting.items[first], sorting.items[second]);
                }
            };
            std.mem.sort(usize, places, Sorting{ .items = self.items, .largest_first = largest_first }, Sorting.comesFirst);
            return places;
        }
    };
}
