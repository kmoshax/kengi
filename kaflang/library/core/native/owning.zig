//! Every value has one owner, who gives its memory back. Zeros own nothing, so what was taken away can be dropped as well.
const std = @import("std");
const process = @import("process.zig");
const Text = @import("text.zig").Text;

/// Whether there can be something in it that has to be given back.
pub fn holdsMemory(comptime Value: type) bool {
    return switch (@typeInfo(Value)) {
        .@"struct" => |info| hasOwnWay(Value) or for (info.field_types, info.field_attrs) |Field, attributes| {
            if (!attributes.@"comptime" and holdsMemory(Field)) break true;
        } else false,
        .@"union" => |info| info.tag_type != null and for (info.field_types) |Field| {
            if (holdsMemory(Field)) break true;
        } else false,
        inline .optional, .array => |info| holdsMemory(info.child),
        else => false,
    };
}

/// Texts, lists, maps, and what is hidden behind an interface or a function.
fn hasOwnWay(comptime Value: type) bool {
    return @hasDecl(Value, "copied");
}

/// Shares nothing with the first.
pub fn copy(value: anytype) @TypeOf(value) {
    const Value = @TypeOf(value);
    if (comptime !holdsMemory(Value)) return value;
    var whole = value;
    each(&whole, .copy);
    return whole;
}

/// Gives back everything that belongs to it.
pub fn drop(place: anytype) void {
    each(place, .drop);
}

/// The same for something that nobody has a name for.
pub fn discard(value: anytype) void {
    var gone = value;
    drop(&gone);
}

/// Still belongs to whoever has it now. Whoever gets this may drop it, and has to call `owned` to keep it.
pub fn lent(value: anytype) @TypeOf(value) {
    var whole = value;
    each(&whole, .lend);
    return whole;
}

/// What native code gives may be a part of what it was given. That part is copied here.
pub fn owned(value: anytype) @TypeOf(value) {
    var whole = value;
    each(&whole, .own);
    return whole;
}

/// Somebody else is the owner now.
pub fn take(place: anytype) @TypeOf(place.*) {
    const Value = @TypeOf(place.*);
    const value = place.*;
    if (comptime holdsMemory(Value)) @memset(@as(*[@sizeOf(Value)]u8, @ptrCast(place)), 0);
    return value;
}

/// What was there before is dropped.
pub fn put(place: anytype, value: @TypeOf(place.*)) void {
    drop(place);
    place.* = value;
}

/// Each place of the array owns one.
pub fn everywhere(comptime Array: type, value: @typeInfo(Array).array.child) Array {
    var made: Array = undefined;
    for (&made) |*item| item.* = copy(value);
    discard(value);
    return made;
}

const What = enum { copy, drop, lend, own };

fn each(place: anytype, comptime what: What) void {
    const Value = @TypeOf(place.*);
    if (comptime !holdsMemory(Value)) return;
    switch (@typeInfo(Value)) {
        .@"struct" => |info| {
            if (comptime hasOwnWay(Value)) return doOwnWay(place, what);
            // What Zig knew while compiling is written in the program.
            inline for (info.field_names, info.field_attrs) |name, attributes| {
                if (!attributes.@"comptime") each(&@field(place, name), what);
            }
        },
        .@"union" => switch (place.*) {
            inline else => |*inside| each(inside, what),
        },
        .optional => if (place.*) |*inside| each(inside, what),
        .array => for (place) |*item| each(item, what),
        else => unreachable,
    }
}

fn doOwnWay(place: anytype, comptime what: What) void {
    switch (what) {
        .copy => place.* = place.copied(),
        .drop => place.drop(),
        .lend => place.* = place.lent(),
        .own => place.settle(),
    }
}

/// What to do with a value whose type is only known to whoever made it.
pub const Holding = struct {
    copy: *const fn (*const anyopaque) *const anyopaque,
    drop: *const fn (*const anyopaque) void,

    pub fn of(comptime Value: type) *const Holding {
        const Known = struct {
            const holding: Holding = .{ .copy = copyKnown, .drop = dropKnown };

            fn copyKnown(value: *const anyopaque) *const anyopaque {
                const known: *const Value = @ptrCast(@alignCast(value));
                return process.keep(copy(known.*));
            }

            fn dropKnown(value: *const anyopaque) void {
                const known: *Value = @ptrCast(@alignCast(@constCast(value)));
                drop(known);
                process.memory.destroy(known);
            }
        };
        return &Known.holding;
    }
};

/// A value somewhere else in memory, that belongs to whoever has this.
pub const Hidden = struct {
    value: ?*const anyopaque = null,
    holding: ?*const Holding = null,
    is_lent: bool = false,

    pub fn of(value: anytype) Hidden {
        return .{ .value = process.keep(value), .holding = .of(@TypeOf(value)) };
    }

    pub fn copied(self: Hidden) Hidden {
        const value = self.value orelse return self;
        return .{ .value = self.holding.?.copy(value), .holding = self.holding };
    }

    pub fn drop(self: *Hidden) void {
        if (self.is_lent) return;
        if (self.value) |value| self.holding.?.drop(value);
    }

    pub fn lent(self: Hidden) Hidden {
        return .{ .value = self.value, .holding = self.holding, .is_lent = true };
    }

    pub fn settle(self: *Hidden) void {
        if (self.is_lent) self.* = self.copied();
    }
};
