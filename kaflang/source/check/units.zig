//! What `unit ms = 0.001s` declares, and what is written after numbers.
const std = @import("std");
const tree = @import("../tree.zig");
const names = @import("names.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Exact = @import("exact.zig").Exact;
const Module = @import("modules.zig").Module;
const Number = @import("number.zig").Number;
const Scope = @import("program.zig").Scope;
const Span = @import("../source.zig").Span;
const Unit = @import("unit.zig").Unit;

/// How much one of it is, counted in units that are not made of others.
pub const Measure = struct {
    unit: Unit = .none,
    factor: Exact,
    /// `T*T` is a number like `T`.
    like: ?Number = null,

    /// Things that are counted whole are `int`, everything else `float`.
    pub fn number(self: Measure) Number {
        if (self.like) |like| return like.with(self.unit);
        for (self.unit.parts) |part| if (!part.base.whole) return Number.float.with(self.unit);
        return (if (self.unit.isNone()) Number.float else Number.int).with(self.unit);
    }
};

pub fn called(checker: *Checker, scope: Scope, text: []const u8, span: Span) Error!Measure {
    return try find(checker, scope, text, span) orelse checker.fail(scope, span, "there is no unit called {s}", .{text});
}

/// `m`, `kg*m/s/s`, or nothing when a part of it is no unit.
pub fn find(checker: *Checker, scope: Scope, text: []const u8, span: Span) Error!?Measure {
    const arena = checker.arena;
    var measure: Measure = .{ .factor = try .of(arena, 1) };
    var divides = false;
    var rest = text;
    while (true) {
        const end = std.mem.indexOfAny(u8, rest, "/*") orelse rest.len;
        const part = try single(checker, scope, rest[0..end], span) orelse return null;
        measure = .{
            .unit = if (divides) try measure.unit.per(arena, part.unit) else try measure.unit.times(arena, part.unit),
            .factor = if (divides) try measure.factor.per(arena, part.factor) else try measure.factor.times(arena, part.factor),
            .like = measure.like orelse part.like,
        };
        if (end == rest.len) return measure;
        divides = rest[end] == '/';
        rest = rest[end + 1 ..];
    }
}

fn single(checker: *Checker, scope: Scope, name: []const u8, span: Span) Error!?Measure {
    const found = try names.findDotted(checker, scope, name, span) orelse return null;
    switch (found) {
        .given => |given| {
            const number = (if (given.is == .type) given.is.type.number() else null) orelse return null;
            return .{ .unit = number.unit, .factor = try .of(checker.arena, 1), .like = number };
        },
        .declared => |declared| return if (declared.item.is == .unit) try measureOf(checker, declared, name) else null,
        .module => return null,
    }
}

fn measureOf(checker: *Checker, declared: Module.Declared, name: []const u8) Error!Measure {
    const unit = declared.item.is.unit;
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    if (std.mem.indexOfScalar(*const tree.Item, checker.measuring.items, declared.item) != null) {
        return checker.fail(scope, unit.names[0].span, "{s} is made of itself", .{unit.names[0].text});
    }
    try checker.measuring.append(checker.arena, declared.item);
    defer _ = checker.measuring.pop();
    if (unit.value) |value| return written(checker, scope, value);

    const own_name = for (unit.names) |each| {
        if (std.mem.eql(u8, each.text, name)) break each;
    } else unit.names[0];
    const parts = try checker.arena.dupe(Unit.Part, &.{.{ .base = try baseOf(checker, scope, unit, own_name.text), .power = 1 }});
    return .{ .unit = .{ .parts = parts }, .factor = try .of(checker.arena, 1) };
}

fn baseOf(checker: *Checker, scope: Scope, unit: tree.Unit, name: []const u8) Error!*const Unit.Base {
    if (checker.bases.get(name.ptr)) |known| return known;
    const base = try checker.new(Unit.Base{ .name = name, .whole = try isWhole(checker, scope, unit) });
    try checker.bases.put(checker.arena, name.ptr, base);
    return base;
}

fn isWhole(checker: *Checker, scope: Scope, unit: tree.Unit) Error!bool {
    const type_ = unit.type orelse return false;
    const found = try names.typeOf(checker, scope, type_);
    const number = found.number() orelse return checker.fail(scope, type_.span, "a unit counts int or float, not {f}", .{found});
    return number.whole;
}

/// The `0.001s` of `unit ms = 0.001s`.
fn written(checker: *Checker, scope: Scope, value: *const tree.Expr) Error!Measure {
    const arena = checker.arena;
    const amount: Exact, const text = switch (value.is) {
        .whole => |whole| .{ try .of(arena, whole.value), whole.unit },
        .decimal => |decimal| .{ try .read(arena, decimal.digits), decimal.unit },
        else => return checker.fail(scope, value.span, "a unit is a number of another one, such as 0.001s", .{}),
    };
    if (amount.top.eqlZero()) return checker.fail(scope, value.span, "a unit cannot be nothing", .{});
    if (text.len == 0) return .{ .factor = amount };
    var measure = try called(checker, scope, text, value.span);
    measure.factor = try measure.factor.times(arena, amount);
    return measure;
}
