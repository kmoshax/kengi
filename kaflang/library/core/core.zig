//! What the core library does in Zig, and what every program needs while it runs.
const std = @import("std");
const bytes = @import("native/bytes.zig");
const crash_ = @import("native/crash.zig");
const list = @import("native/list.zig");
const map = @import("native/map.zig");
const owning = @import("native/owning.zig");
const text = @import("native/text.zig");
const values = @import("native/values.zig");
const function = @import("native/function.zig");
const growing = @import("native/growing.zig");
const show = @import("native/show.zig");
const process = @import("native/process.zig");
const things = @import("native/things.zig");
const turns = @import("native/turns.zig");
const outside = @import("native/outside.zig");

pub const List = list.List;
pub const Map = map.Map;
pub const Text = text.Text;
pub const Letter = text.Letter;
pub const Numeral = bytes.Numeral;
pub const Function = function.Function;
pub const Hidden = owning.Hidden;

pub const print = process.print;
pub const start = process.start;
pub const end = process.end;
pub const flush = process.flush;
pub const complain = process.complain;
pub const crash = crash_.crash;
pub const Panic = crash_.Panic;
pub const fellOver = crash_.fellOver;
pub const io = &process.io;
pub const environ = &process.environ;
pub const lasting = process.lasting;
pub const before_end = &process.before_end;
pub const memory = &process.memory;
pub const space = process.space;
pub const giveBack = process.giveBack;

pub const copy = owning.copy;
pub const drop = owning.drop;
pub const discard = owning.discard;
pub const owned = owning.owned;
pub const lent = owning.lent;
pub const take = owning.take;
pub const put = owning.put;
pub const everywhere = owning.everywhere;

pub const equal = values.equal;
pub const before = values.before;
pub const join = show.join;
pub const joined = growing.joined;
pub const grow = growing.grow;
pub const written = show.written;
pub const Show = show.Show;
pub const showing = show.showing;

pub const At = things.At;
pub const Thing = things.Thing;
pub const Any = things.Any;
pub const send = things.send;
pub const there = things.there;
pub const inState = things.inState;
pub const finishAll = turns.finishAll;
pub const together = turns.together;
pub const allGood = turns.allGood;

/// For libraries that do something slow.
pub const elsewhere = outside.elsewhere;
pub const beside = outside.beside;
pub const sleep = outside.sleep;

/// What a function gives that may fail.
pub fn Result(comptime Good: type, comptime Bad: type) type {
    return union(enum) {
        good: Good,
        bad: Bad,

        pub const is_result = true;
    };
}

/// `0..<10` and `'a'..='z'`
pub fn Range(comptime Item: type) type {
    return struct {
        from: Item,
        to: Item,
        reached: bool,

        const Self = @This();
        pub const is_range = true;

        pub fn count(self: Self) Count {
            const is_empty = if (self.reached) self.from > self.to else self.from >= self.to;
            return .{ .now = self.from, .to = self.to, .reached = self.reached, .over = is_empty };
        }

        pub const Count = struct {
            now: Item,
            to: Item,
            reached: bool,
            over: bool,

            pub fn next(self: *Count) ?Item {
                if (self.over) return null;
                const now = self.now;
                const is_last = now == self.to or (!self.reached and now + 1 == self.to);
                if (is_last) self.over = true else self.now += 1;
                return now;
            }
        };
    };
}

/// What is behind an interface, if it is one of these.
pub fn back(comptime Value: type, of: anytype, table: @TypeOf(of.table)) ?Value {
    if (of.table != table) return null;
    const value: *const Value = @ptrCast(@alignCast(of.hidden.value.?));
    return value.*;
}

/// The same number in another type.
pub fn number(comptime Number: type, value: anytype) Number {
    const from_whole = @typeInfo(@TypeOf(value)) == .int;
    const to_whole = @typeInfo(Number) == .int;
    if (from_whole and to_whole) return @intCast(value);
    return if (from_whole) @floatFromInt(value) else @floatCast(value);
}

/// The numbers of a tuple side by side.
pub fn vector(comptime Vector: type, parts: anytype) Vector {
    var made: Vector = undefined;
    inline for (parts, 0..) |part, i| made[i] = number(@typeInfo(Vector).vector.child, part);
    return made;
}

pub fn abs(value: anytype) @TypeOf(value) {
    const Value = @TypeOf(value);
    const Part = if (@typeInfo(Value) == .vector) @typeInfo(Value).vector.child else Value;
    return if (@typeInfo(Part) == .int) @intCast(@abs(value)) else @abs(value);
}

/// A place in a list. What is below zero becomes too large for any list, so one check finds both.
pub inline fn place(at: i64) usize {
    return @bitCast(at);
}

/// The place behind this one. `0..=-1` is empty.
pub inline fn after(at: i64) usize {
    return place(at) +% 1;
}

pub fn shiftLeft(value: anytype, by: anytype) @TypeOf(value) {
    return value << @intCast(by);
}

pub fn shiftRight(value: anytype, by: anytype) @TypeOf(value) {
    return value >> @intCast(by);
}
