const std = @import("std");
const bytes_ = @import("bytes.zig");
const crash = @import("crash.zig").crash;
const owning = @import("owning.zig");
const process = @import("process.zig");
const result = @import("result.zig");
const show = @import("show.zig");
const together = @import("together.zig");
const values = @import("values.zig");
const Text = @import("text.zig").Text;

/// `[T]`
pub fn List(comptime Item: type) type {
    return struct {
        items: []Item = &.{},
        /// How many items fit into the memory that belongs to this list. A list with items and no memory shows a part
        /// of something else.
        capacity: usize = 0,

        const Self = @This();
        pub const is_list = true;
        pub const Inside = Item;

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

        /// `item` belongs to the list from now on.
        pub fn repeated(item: Item, times: i64) Self {
            if (times < 0) crash("a list cannot hold less than nothing");
            const count_: usize = @intCast(times);
            if (@inComptime()) {
                const fixed: [count_]Item = @splat(item);
                return part(&fixed);
            }
            const kept = process.space(Item, count_);
            if (comptime owning.holdsMemory(Item)) {
                if (count_ == 0) owning.discard(item);
                for (kept, 1..) |*each, number| each.* = if (number < count_) owning.copy(item) else item;
            } else {
                @memset(kept, item);
            }
            return .{ .items = kept, .capacity = kept.len };
        }

        pub fn part(items: []const Item) Self {
            return .{ .items = @constCast(items) };
        }

        pub fn empty(capacity: usize) Self {
            return .{ .items = process.space(Item, capacity)[0..0], .capacity = capacity };
        }

        pub fn copied(self: Self) Self {
            if (self.items.len > 0) process.noteCopy();
            const fresh: Self = .of(self.items);
            if (comptime owning.holdsMemory(Item)) for (fresh.items) |*item| {
                item.* = owning.copy(item.*);
            };
            return fresh;
        }

        pub fn drop(self: *Self) void {
            if (self.capacity == 0) return;
            if (comptime owning.holdsMemory(Item)) for (self.items) |*item| owning.drop(item);
            process.giveBack(Item, self.items.ptr[0..self.capacity]);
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

        /// `more` belongs to this list from now on. What it only shows is copied, also when that is a part of this one.
        pub fn join(self: *Self, more: Self) void {
            const count_before = self.items.len;
            const shown_at = self.placeOf(more);
            self.reserve(count_before + more.items.len);
            self.items.len += more.items.len;

            const from: []const Item = if (shown_at) |at| self.items[at..][0..more.items.len] else more.items;
            const to = self.items[count_before..];
            @memcpy(to, from);
            if (more.capacity > 0) return process.giveBack(Item, more.items.ptr[0..more.capacity]);
            if (comptime owning.holdsMemory(Item)) for (to) |*item| {
                item.* = owning.copy(item.*);
            };
        }

        /// Where the other one begins in the memory of this one, if it is a part of it.
        fn placeOf(self: Self, other: Self) ?usize {
            if (@sizeOf(Item) == 0 or other.items.len == 0) return null;
            const start = @intFromPtr(self.items.ptr);
            const at = @intFromPtr(other.items.ptr);
            return if (at >= start and at < start + self.items.len * @sizeOf(Item)) (at - start) / @sizeOf(Item) else null;
        }

        fn reserve(self: *Self, count_: usize) void {
            if (count_ <= self.capacity) return;
            self.growTo(@max(count_, self.capacity * 2));
        }

        fn grow(self: *Self) void {
            self.growTo(@max(8, self.capacity * 2));
        }

        fn growTo(self: *Self, count_: usize) void {
            // Nothing takes no room.
            if (@sizeOf(Item) == 0) {
                self.capacity = std.math.maxInt(usize);
                return;
            }
            const before = self.items.ptr[0..self.capacity];
            const larger = process.more(Item, before, count_);
            self.* = .{ .items = larger[0..self.items.len], .capacity = larger.len };
        }

        pub fn removeLast(self: *Self) ?Item {
            if (self.items.len == 0) return null;
            const last = self.items[self.items.len - 1];
            self.items.len -= 1;
            return last;
        }

        pub fn insert(self: *Self, item: Item, at: i64) void {
            const place: usize = @bitCast(at);
            const later = self.items[place..].len;
            self.append(item);
            const moved = self.items[place..];
            @memmove(moved[1..], moved[0..later]);
            moved[0] = item;
        }

        pub fn remove(self: *Self, at: i64) Item {
            const place: usize = @bitCast(at);
            const item = self.items[place];
            @memmove(self.items[place .. self.items.len - 1], self.items[place + 1 ..]);
            self.items.len -= 1;
            return item;
        }

        pub fn mapTogether(self: Self, change: anytype, at_most: ?i64) together.Mapped(@TypeOf(change)) {
            return together.map(self.items, change, at_most);
        }

        pub fn contains(self: Self, wanted: Item) bool {
            return self.index(wanted) != null;
        }

        pub fn index(self: Self, wanted: Item) ?i64 {
            for (self.items, 0..) |item, i| if (values.equal(item, wanted)) return @intCast(i);
            return null;
        }

        pub fn sorted(self: Self, order: anytype, by: anytype) result.Through(Self, @TypeOf(by)) {
            var keys: List(result.Good(@TypeOf(by).Gives)) = .empty(self.items.len);
            defer keys.drop();
            for (self.items) |item| {
                const key = by.run(.{item});
                if (comptime result.mayFail(@TypeOf(key))) switch (key) {
                    .good => |good| keys.append(good),
                    .bad => |bad| return .{ .bad = bad },
                } else keys.append(key);
            }

            const places = keys.placesInOrder(order == .descending);
            defer process.giveBack(usize, places);
            var found: Self = .empty(self.items.len);
            for (places) |from| found.append(owning.lent(self.items[from]));
            return result.good(result.Through(Self, @TypeOf(by)), found);
        }

        pub fn reversed(self: Self) Self {
            var found: Self = .empty(self.items.len);
            var left = self.items.len;
            while (left > 0) : (left -= 1) found.append(owning.lent(self.items[left - 1]));
            return found;
        }

        /// Of a list of numbers.
        pub fn bytes(self: Self) List(u8) {
            return bytes_.of(Item, self.items);
        }

        // Of a list of bytes.

        pub fn latin1(self: Self) Text {
            const scratch = process.beginText();
            for (self.items) |letter| show.plain(scratch, @as(u21, letter)) catch @panic("there is no memory left");
            return process.endText();
        }

        pub fn numbers(comptime Number: type, self: Self, at: i64, count_: i64) List(Number) {
            return bytes_.several(Number, self.items, at, count_);
        }

        pub fn @"i8"(self: Self, at: i64) i8 {
            return bytes_.one(i8, self.items, at);
        }

        pub fn @"u16"(self: Self, at: i64) u16 {
            return bytes_.one(u16, self.items, at);
        }

        pub fn @"i16"(self: Self, at: i64) i16 {
            return bytes_.one(i16, self.items, at);
        }

        pub fn @"u32"(self: Self, at: i64) u32 {
            return bytes_.one(u32, self.items, at);
        }

        pub fn @"i32"(self: Self, at: i64) i32 {
            return bytes_.one(i32, self.items, at);
        }

        pub fn @"u64"(self: Self, at: i64) u64 {
            return bytes_.one(u64, self.items, at);
        }

        pub fn @"i64"(self: Self, at: i64) i64 {
            return bytes_.one(i64, self.items, at);
        }

        pub fn @"f32"(self: Self, at: i64) f32 {
            return bytes_.one(f32, self.items, at);
        }

        pub fn @"f64"(self: Self, at: i64) f64 {
            return bytes_.one(f64, self.items, at);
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
