//! What the core library does in Zig, and what every program needs while it runs.
const std = @import("std");
const bytes = @import("native/bytes.zig");
const crash_ = @import("native/crash.zig");
const deep = @import("native/deep.zig");
const each_case = @import("native/each_case.zig");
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
const together_ = @import("native/together.zig");
const turns = @import("native/turns.zig");
const outside = @import("native/outside.zig");

pub const List = list.List;
pub const Map = map.Map;
pub const EachCase = each_case.EachCase;
pub const placeOf = each_case.placeOf;
pub const forEachCase = each_case.forEachCase;
pub const Text = text.Text;
pub const Letter = text.Letter;
pub const Numeral = bytes.Numeral;
pub const Function = function.Function;
pub const Hidden = owning.Hidden;
pub const Result = @import("native/result.zig").Result;

pub const print = process.print;
pub const start = process.start;
pub const end = process.end;
pub const leave = process.leave;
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
pub const Deep = deep.Deep;
pub const reached = deep.reached;
pub const Reached = deep.Reached;
pub const asField = deep.asField;
pub const orNothing = @import("native/tiny.zig").orNothing;

pub const equal = values.equal;
pub const caseOf = values.caseOf;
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
pub const together = together_.together;
pub const allGood = together_.allGood;

/// For libraries that do something slow.
pub const elsewhere = outside.elsewhere;
pub const beside = outside.beside;
pub const sleep = outside.sleep;

/// `0..<10` and `'a'..='z'`
pub fn Range(comptime Item: type) type {
    return struct {
        from: Item,
        to: Item,
        reached: bool,

        const Self = @This();
        pub const is_range = true;

        pub fn count(self: Self) i64 {
            return @intCast(self.each().left);
        }

        pub fn contains(self: Self, item: Item) bool {
            return item >= self.from and if (self.reached) item <= self.to else item < self.to;
        }

        pub fn each(self: Self) Each {
            const is_empty = if (self.reached) self.from > self.to else self.from >= self.to;
            const way = @as(i128, self.to) - self.from;
            return .{ .now = self.from, .left = if (is_empty) 0 else @intCast(way + @intFromBool(self.reached)) };
        }

        pub const Each = struct {
            now: Item,
            left: u64,

            pub inline fn next(self: *Each) ?Item {
                if (self.left == 0) return null;
                self.left -= 1;
                defer self.now +%= 1;
                return self.now;
            }
        };
    };
}

/// The next number, unless this was the last. Behind the last one there may be none that the type can hold.
pub inline fn goOn(at: anytype, last: @TypeOf(at.*)) bool {
    if (at.* == last) return false;
    at.* += 1;
    return true;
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
