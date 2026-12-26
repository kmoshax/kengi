//! What is lent to a function is code of whoever calls it. When it fails, the function cannot know what to do about that, so it ends and
//! hands the mistake on: `try words.map(word => try number(word))`. `map` says nothing about it, and is made once more for that.
const std = @import("std");
const code = @import("code.zig");
const interfaces = @import("interfaces.zig");
const program = @import("program.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = code.Expr;
const Function = program.Function;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const Types = @import("types.zig").Types;

/// What fails in a function that is written in a call.
pub const Failing = struct {
    /// Nothing while nothing fails. `.any` when there are several.
    with: ?With = null,
    /// Whether a `try` or `fail` stands in there. Otherwise it is only handed through, from what was lent to the function around it.
    is_said: bool = false,

    /// `try value`
    pub fn tries(self: *Failing, body: *Body, value: *const Expr, span: Span) Error!*const Expr {
        self.is_said = true;
        try self.add(body, .of(value.type), span);
        return attempt(body, value);
    }

    /// `fail mistake`
    pub fn fails(self: *Failing, body: *Body, span: Span) Error!void {
        self.is_said = true;
        return self.add(body, .any, span);
    }

    fn add(self: *Failing, body: *Body, with: With, span: Span) Error!void {
        const before = self.with orelse {
            self.with = with;
            return;
        };
        if (std.meta.eql(before, with)) return;
        try before.becomeAny(body, span);
        try with.becomeAny(body, span);
        self.with = .any;
    }
};

pub const With = union(enum) {
    any,
    only: *const Type,

    fn of(type_: *const Type) With {
        const only = type_.is.fails.mistake orelse return .any;
        return .{ .only = only };
    }

    fn becomeAny(self: With, body: *Body, span: Span) Error!void {
        if (self != .only) return;
        const any = try interfaces.anyMistake(body.checker, body.scope, span);
        _ = try interfaces.answer(body.checker, any.is.interface, self.only, body.scope, span);
    }

    fn mistake(self: With) ?*const Type {
        return if (self == .only) self.only else null;
    }
};

/// Nobody has to say `try`, because nobody here knows that this fails.
pub fn handOn(body: *Body, value: *const Expr, span: Span) Error!*const Expr {
    if (value.type.is != .fails) return value;
    const with: With = .of(value.type);
    if (body.failing) |failing| {
        try failing.add(body, with, span);
        return attempt(body, value);
    }
    if (body.stays) |stays| return body.fail(span, "{s} cannot leave", .{stays});
    if (goesAsAny(body)) try with.becomeAny(body, span);
    return attempt(body, value);
}

fn goesAsAny(body: *const Body) bool {
    return body.function.?.through.?.with == .any;
}

fn attempt(body: *Body, value: *const Expr) Error!*const Expr {
    return body.expr(value.type.is.fails.value, .{ .attempt = value });
}

/// What gives `value` when nothing fails.
pub fn typeOf(types: *Types, value: *const Type, with: With) error{OutOfMemory}!*const Type {
    return types.of(.{ .fails = .{ .value = value, .mistake = with.mistake() } });
}

/// Whether it is what is wanted, and only may fail too.
pub fn isLike(given: *const Type, wanted: *const Type) bool {
    if (given.is != .function or wanted.is != .function) return false;
    const one = given.is.function;
    const other = wanted.is.function;
    const is_like = one.gives.is == .fails and one.gives.is.fails.value == other.gives;
    return is_like and std.mem.eql(*const Type, one.receives, other.receives);
}

/// What goes through a function because of what is lent to it.
pub const Through = struct {
    with: With,
    /// The type of each thing that it receives, and that of a function says that it fails.
    receives: []const *const Type = &.{},

    /// What the function gives now. It may fail by itself too.
    pub fn gives(self: *Through, types: *Types, usual: *const Type) error{OutOfMemory}!*const Type {
        if (usual.is != .fails) return typeOf(types, usual, self.with);
        if (!std.meta.eql(self.with, With.of(usual))) self.with = .any;
        return typeOf(types, usual.is.fails.value, self.with);
    }

    /// Nothing when nothing of what is given fails.
    pub fn of(body: *Body, function: *const Function, given: []const *const Expr, span: Span) Error!?Through {
        var failing: Failing = .{};
        const receives = try body.checker.arena.alloc(*const Type, given.len);
        for (function.receives[0..given.len], given, receives) |received, value, *type_| {
            const fails_too = received.local.is_only_called and value.type != received.local.type;
            type_.* = if (fails_too) value.type else received.local.type;
            if (fails_too) try failing.add(body, .of(value.type.is.function.gives), span);
        }
        const with = failing.with orelse return null;
        return .{ .with = with, .receives = receives };
    }

    /// Of a function inside of another one, which uses what was lent to that.
    pub fn ofAround(body: *Body, around: Function.Around, span: Span) Error!?Through {
        var failing: Failing = .{};
        for (around.receives) |received| if (received.local.hands_on) {
            try failing.add(body, .of(received.local.type.is.function.gives), span);
        };
        for (around.functions) |other| if (other.function.?.through) |through| try failing.add(body, through.with, span);
        const with = failing.with orelse return null;
        return .{ .with = with };
    }
};

/// Whether somebody has written there that something fails, and so has to write `try` before the call too.
pub fn isSaid(given: []const *const Expr) bool {
    return for (given) |value| {
        const is_function = value.type.is == .function and value.type.is.function.gives.is == .fails;
        if (!is_function) continue;
        const is_said = switch (value.is) {
            .function => |function| function.says_failing,
            .local => |local| !local.hands_on,
            else => true,
        };
        if (is_said) break true;
    } else false;
}
