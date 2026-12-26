//! Turns a value into another type, where that needs no asking.
const std = @import("std");
const interfaces = @import("interfaces.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Number = @import("number.zig").Number;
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
            if (value.type.is == .maybe) return whenThere(body, value, inside, span);
            const present = try tryFit(body, value, inside, span) orelse return null;
            return try body.expr(to, .{ .convert = present });
        },
        .text => return if (value.type.is == .letter) try body.expr(to, .{ .convert = value }) else null,
        .number => |number| {
            if (value.type.is == .tuple) return partsAs(body, value, number, to);
            const from = value.type.number() orelse return null;
            if (number.takes(from)) return try body.expr(to, .{ .convert = value });
            // A sum of numbers that are written out, as in `16 - 1`.
            const is_known = value.is == .whole and number.whole and number.wide == 1 and number.unit.eql(from.unit);
            return if (is_known and number.canHold(value.is.whole)) try body.expr(to, .{ .whole = value.is.whole }) else null;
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

/// A `Dog?` is an `Actor?`, because a `Dog` is an `Actor`.
fn whenThere(body: *Body, value: *const Expr, to: *const Type, span: Span) Error!?*const Expr {
    const local = try values.hidden(body, value.type.is.maybe, span);
    local.part_of = value;
    const present = try tryFit(body, try body.expr(local.type, .{ .local = local }), to, span) orelse return null;
    return try values.whenThere(body, value, local, present);
}

/// `(x, y, z)` is a `vec3`, when all three are numbers that fit into it.
fn partsAs(body: *Body, value: *const Expr, number: Number, to: *const Type) Error!?*const Expr {
    const parts = value.type.is.tuple;
    if (number.wide == 1 or parts.len != number.wide) return null;
    for (parts) |part| {
        const from = part.type.number() orelse return null;
        if (part.name != null or !number.part().takes(from)) return null;
    }
    return try body.expr(to, .{ .convert = value });
}
