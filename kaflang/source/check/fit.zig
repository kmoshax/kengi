//! Turns a value into another type, where that needs no asking.
const std = @import("std");
const interfaces = @import("interfaces.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub fn fit(body: *Body, value: *const Expr, to: *const Type, span: Span) Error!*const Expr {
    return try tryFit(body, value, to, span) orelse body.fail(span, "wanted {f}, found {f}", .{ to, value.type });
}

/// Nothing when it does not become one by itself.
pub fn tryFit(body: *Body, value: *const Expr, to: *const Type, span: Span) Error!?*const Expr {
    if (value.type == to or value.type.is == .never) return value;

    switch (to.is) {
        .maybe => |inside| {
            if (value.type.is == .null) return try body.expr(to, .null);
            const present = try tryFit(body, value, inside, span) orelse return null;
            return try body.expr(to, .{ .convert = present });
        },
        .text => return if (value.type.is == .letter) try body.expr(to, .{ .convert = value }) else null,
        .number => |number| {
            const from = value.type.number() orelse return null;
            return if (number.takes(from)) try body.expr(to, .{ .convert = value }) else null;
        },
        .kind => |kind| {
            const is_one = value.type.is == .thing and value.type.is.thing.kind == kind;
            return if (is_one) try body.expr(to, .{ .convert = value }) else null;
        },
        .interface => |interface| {
            if (!try interfaces.follows(body.checker, value.type, interface)) return null;
            _ = try interfaces.answer(body.checker, interface, value.type, body.scope, span);
            return try body.expr(to, .{ .convert = value });
        },
        else => return null,
    }
}
