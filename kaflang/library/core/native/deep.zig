//! What would otherwise lie inside of itself, such as the next one in a chain or the two sides of a sum.
const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");

/// A value somewhere else in memory, that belongs to whoever has this. What may be missing takes no memory when it is.
pub fn Deep(comptime Value: type) type {
    return struct {
        at: ?*Value = null,
        is_lent: bool = false,

        const Self = @This();
        pub const Inside = Value;
        pub const is_deep = true;

        pub fn of(value: Value) Self {
            if (@typeInfo(Value) == .optional and value == null) return .{};
            return .{ .at = process.keep(value) };
        }

        /// To look at it.
        pub fn seen(self: Self) *const Value {
            if (self.at) |there| return there;
            return if (@typeInfo(Value) == .optional) &@as(Value, null) else unreachable;
        }

        /// To change it.
        pub fn place(self: *Self) *Value {
            if (self.at == null) self.at = process.keep(@as(Value, if (@typeInfo(Value) == .optional) null else unreachable));
            return self.at.?;
        }

        /// Somebody else is the owner now.
        pub fn taken(self: *Self) Value {
            const value = self.seen().*;
            if (self.at) |there| process.memory.destroy(there);
            self.* = .{};
            return value;
        }

        pub fn copied(self: Self) Self {
            const there = self.at orelse return .{};
            process.noteCopy();
            const own = process.keep(there.*);
            later(own, copyInside);
            return .{ .at = own };
        }

        pub fn drop(self: *Self) void {
            if (!self.is_lent) if (self.at) |there| later(there, dropInside);
        }

        pub fn lent(self: Self) Self {
            return .{ .at = self.at, .is_lent = true };
        }

        pub fn settle(self: *Self) void {
            if (self.is_lent) self.* = self.copied();
        }

        fn copyInside(place_: *anyopaque) void {
            const own: *Value = @ptrCast(@alignCast(place_));
            own.* = owning.copy(own.*);
        }

        fn dropInside(place_: *anyopaque) void {
            const gone: *Value = @ptrCast(@alignCast(place_));
            owning.drop(gone);
            process.memory.destroy(gone);
        }
    };
}

/// The value itself, wherever a field has it.
pub fn reached(field: anytype) Reached(@TypeOf(field)) {
    return if (comptime isDeep(@TypeOf(field))) field.seen().* else field;
}

pub fn Reached(comptime Field: type) type {
    return if (isDeep(Field)) Field.Inside else Field;
}

/// The other way round.
pub fn asField(comptime Field: type, value: Reached(Field)) Field {
    return if (comptime isDeep(Field)) .of(value) else value;
}

pub fn isDeep(comptime Field: type) bool {
    return @typeInfo(Field) == .@"struct" and @hasDecl(Field, "is_deep");
}

/// A chain may be longer than there is room for calls inside of calls. So what lies deeper than this waits until those above have ended.
const deepest = 100;

const Work = struct { place: *anyopaque, do: *const fn (*anyopaque) void };

threadlocal var depth: usize = 0;
threadlocal var waiting: std.ArrayList(Work) = .empty;

fn later(place: *anyopaque, do: *const fn (*anyopaque) void) void {
    if (depth == deepest) return waiting.append(process.lasting, .{ .place = place, .do = do }) catch @panic("there is no memory left");

    depth += 1;
    defer depth -= 1;
    do(place);
    if (depth > 1) return;

    while (waiting.pop()) |work| work.do(work.place);
    waiting.clearAndFree(process.lasting);
}
