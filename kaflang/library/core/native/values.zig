//! What works for every value by itself: comparing it, and finding it again in a map.
const std = @import("std");

const there = @import("things.zig").there;

const Text = @import("text.zig").Text;

fn isListOrMap(comptime Value: type) bool {
    return @typeInfo(Value) == .@"struct" and (@hasDecl(Value, "is_list") or @hasDecl(Value, "is_map"));
}

pub fn equal(one: anytype, other: @TypeOf(one)) bool {
    const Value = @TypeOf(one);
    if (Value == Text) return std.mem.eql(u8, one.slice(), other.slice());
    switch (@typeInfo(Value)) {
        .@"struct" => |info| {
            if (comptime isListOrMap(Value)) return if (@hasDecl(Value, "is_list")) sameItems(one.items, other.items) else sameEntries(one, other);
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
    for (one.keys(), one.held()) |key, value| {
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
    var hasher: std.hash.Wyhash = .init(0);
    addTo(&hasher, value);
    return hasher.final();
}

fn addTo(hasher: *std.hash.Wyhash, value: anytype) void {
    const Value = @TypeOf(value);
    if (Value == Text) {
        hasher.update(value.slice());
        return hasher.update(&.{0});
    }
    switch (@typeInfo(Value)) {
        .@"struct" => |info| {
            if (@hasDecl(Value, "is_list")) {
                for (value.items) |item| addTo(hasher, item);
                return;
            }
            inline for (info.field_names) |name| addTo(hasher, @field(value, name));
        },
        .optional => {
            hasher.update(&.{@intFromBool(value != null)});
            if (value) |inside| addTo(hasher, inside);
        },
        .array => for (value) |item| addTo(hasher, item),
        .vector => |vector| for (@as([vector.len]vector.child, value)) |part| addTo(hasher, part),
        .@"union" => {
            addTo(hasher, std.meta.activeTag(value));
            switch (value) {
                inline else => |inside| addTo(hasher, inside),
            }
        },
        .@"enum" => addTo(hasher, @backingInt(value)),
        // 0 and -0 are equal.
        .float => hasher.update(std.mem.asBytes(&(value + 0))),
        .void => {},
        else => hasher.update(std.mem.asBytes(&value)),
    }
}
