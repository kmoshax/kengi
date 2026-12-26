//! What works for every value by itself: comparing it, and finding it again in a map.
const std = @import("std");

const there = @import("things.zig").there;

const Text = @import("text.zig").Text;

fn isListOrMap(comptime Value: type) bool {
    return @typeInfo(Value) == .@"struct" and (@hasDecl(Value, "is_list") or @hasDecl(Value, "is_map"));
}

/// An enum that may be missing has one case more: `null`.
pub fn caseOf(value: anytype) CaseOf(@TypeOf(value)) {
    const present = value orelse return .null;
    const Tag = if (@typeInfo(@TypeOf(present)) == .@"union") std.meta.Tag(@TypeOf(present)) else @TypeOf(present);
    switch (@as(Tag, present)) {
        inline else => |case| return @field(CaseOf(@TypeOf(value)), @tagName(case)),
    }
}

fn CaseOf(comptime Maybe: type) type {
    const names = std.meta.fieldNames(std.meta.Child(Maybe)) ++ .{"null"};
    return @Enum(u16, .exhaustive, names, &std.simd.iota(u16, names.len));
}

pub fn equal(one: anytype, other: @TypeOf(one)) bool {
    const Value = @TypeOf(one);
    if (Value == Text) return std.mem.eql(u8, one.slice(), other.slice());
    switch (@typeInfo(Value)) {
        .@"struct" => |info| {
            if (comptime isListOrMap(Value)) return if (@hasDecl(Value, "is_list")) sameItems(one.items, other.items) else sameEntries(one, other);
            if (@hasDecl(Value, "is_deep")) return equal(one.seen().*, other.seen().*);
            inline for (info.field_names) |name| if (!equal(@field(one, name), @field(other, name))) return false;
            return true;
        },
        .optional => {
            const inside = there(one) orelse return there(other) == null;
            return equal(inside, there(other) orelse return false);
        },
        .array => return sameItems(&one, &other),
        .vector => return @reduce(.And, one == other),
        .@"union" => {
            if (std.meta.activeTag(one) != std.meta.activeTag(other)) return false;
            switch (one) {
                inline else => |inside, tag| return equal(inside, @field(other, @tagName(tag))),
            }
        },
        else => return one == other,
    }
}

fn sameItems(one: anytype, other: @TypeOf(one)) bool {
    if (one.len != other.len) return false;
    for (one, other) |item, same| if (!equal(item, same)) return false;
    return true;
}

fn sameEntries(one: anytype, other: @TypeOf(one)) bool {
    if (one.count() != other.count()) return false;
    for (one.keySlice(), one.valueSlice()) |key, value| {
        const same = other.get(key) orelse return false;
        if (!equal(value, same)) return false;
    }
    return true;
}

/// Whether the first is smaller. Texts are compared letter by letter, and tuples part by part.
pub fn before(one: anytype, other: @TypeOf(one)) bool {
    const Value = @TypeOf(one);
    if (Value == Text) return std.mem.lessThan(u8, one.slice(), other.slice());
    switch (@typeInfo(Value)) {
        .int, .float => return one < other,
        .bool => return !one and other,
        .@"struct" => |info| if (info.is_tuple) {
            inline for (one, other) |part, same| {
                if (before(part, same)) return true;
                if (before(same, part)) return false;
            }
            return false;
        },
        else => {},
    }
    @compileError("this has no order");
}

pub fn hash(value: anytype) u64 {
    return hashBehind(0, value);
}

/// `before` is the hash of everything that stands before this.
fn hashBehind(before_: u64, value: anytype) u64 {
    const Value = @TypeOf(value);
    if (Value == Text) return std.hash.Wyhash.hash(before_, value.slice());
    switch (@typeInfo(Value)) {
        .@"struct" => |info| {
            if (@hasDecl(Value, "is_list")) {
                var all = mixed(before_, value.items.len);
                for (value.items) |item| all = hashBehind(all, item);
                return all;
            }
            if (@hasDecl(Value, "is_deep")) return hashBehind(before_, value.seen().*);
            var all = before_;
            inline for (info.field_names) |name| all = hashBehind(all, @field(value, name));
            return all;
        },
        .optional => return if (value) |inside| hashBehind(mixed(before_, 1), inside) else mixed(before_, 0),
        .array => {
            var all = before_;
            for (value) |item| all = hashBehind(all, item);
            return all;
        },
        .vector => |vector| return hashBehind(before_, @as([vector.len]vector.child, value)),
        .@"union" => {
            const case = hashBehind(before_, std.meta.activeTag(value));
            return switch (value) {
                inline else => |inside| hashBehind(case, inside),
            };
        },
        .@"enum" => return hashBehind(before_, @backingInt(value)),
        // 0 and -0 are equal.
        .float => |float| return mixed(before_, @as(@Int(.unsigned, float.bits), @bitCast(value + 0))),
        .int => |int| return mixed(before_, @as(@Int(.unsigned, int.bits), @bitCast(value))),
        .bool => return mixed(before_, @intFromBool(value)),
        .pointer => return mixed(before_, @intFromPtr(value)),
        .void => return before_,
        else => @compileError("nothing looks this up"),
    }
}

/// Every bit of both reaches all others when a product is folded (Wang Yi, "wyhash").
inline fn mixed(before_: u64, part: u64) u64 {
    const product = @as(u128, before_ ^ 0xa0761d6478bd642f) * (part ^ 0xe7037ed1a0b428db);
    return @as(u64, @truncate(product)) ^ @as(u64, @truncate(product >> 64));
}
