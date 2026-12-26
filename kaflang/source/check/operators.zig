//! `+`, `==`, `&&` and the others.
const std = @import("std");
const tree = @import("../tree.zig");
const calls = @import("calls.zig");
const declarations = @import("declarations.zig");
const fit = @import("fit.zig");
const members = @import("members.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Number = @import("number.zig").Number;
const Operator = tree.Operator;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub fn two(body: *Body, written: *const tree.Expr) Error!*const Expr {
    const parts = written.is.two;
    const operator = parts.operator;
    switch (operator) {
        .@"&&", .@"||" => {
            const boolean = try body.plain(.boolean);
            const left = try values.settled(body, parts.left, boolean);
            const right = try values.settled(body, parts.right, boolean);
            return body.expr(boolean, .{ .two = .{ .operator = operator, .left = left, .right = right } });
        },
        else => {},
    }

    // A bare number becomes whatever the other side is.
    if (adapts(parts.left)) {
        const right = try values.settled(body, parts.right, null);
        const left = try values.adapted(body, parts.left, try likeOther(body, operator, right.type, parts.left));
        return combine(body, operator, left, right, parts.right.span, written.span);
    }
    const left = try values.settled(body, parts.left, null);
    return withLeft(body, operator, left, parts.left.span, parts.right, written.span);
}

pub fn withLeft(body: *Body, operator: Operator, left: *const Expr, left_span: Span, written_right: *const tree.Expr, span: Span) Error!*const Expr {
    if (left.type.is == .structure) return ownOperator(body, operator, left, left_span, written_right, span);

    const asks_case = left.type.present().is == .enumeration and written_right.is == .case and (operator == .@"==" or operator == .@"!=");
    if (asks_case) return isCase(body, operator, left, written_right.is.case, written_right.span);

    const joins = left.type.is == .list and operator == .@"+";
    const right = if (adapts(written_right))
        try values.adapted(body, written_right, try likeOther(body, operator, left.type, written_right))
    else
        try values.settled(body, written_right, if (joins) left.type else null);
    return combine(body, operator, left, right, written_right.span, span);
}

/// `payment == .card`, whatever it carries.
fn isCase(body: *Body, operator: Operator, of: *const Expr, name: []const u8, span: Span) Error!*const Expr {
    const enumeration = of.type.present().is.enumeration;
    try declarations.readyEnum(body.checker, enumeration);
    const index = enumeration.caseIndex(name) orelse return body.fail(span, "{f} has no .{s}", .{ of.type.present(), name });

    const boolean = try body.plain(.boolean);
    const is_it = try body.expr(boolean, .{ .is_case = .{ .of = of, .index = index } });
    return if (operator == .@"==") is_it else body.expr(boolean, .{ .not = is_it });
}

fn adapts(written: *const tree.Expr) bool {
    if (values.inBrackets(written)) |inside| return adapts(inside);
    return switch (written.is) {
        .whole, .decimal, .case, .tuple, .map => true,
        .call => |call| call.of.is == .case,
        else => values.isBareNumber(written),
    };
}

/// What a bare number next to this type is. `10m * 2` is twice as much of the same unit.
fn likeOther(body: *Body, operator: Operator, other: *const Type, written: *const tree.Expr) Error!*const Type {
    const number = other.number() orelse return other.present();
    return switch (operator) {
        .@"*", .@"*%", .@"/", .@"<<", .@">>" => {
            const plain = number.with(.none);
            return body.checker.types.number(if (values.isBareNumber(written)) plain.part() else plain);
        },
        else => other,
    };
}

/// A struct may say itself what `+ - * / <` mean.
fn ownOperator(body: *Body, operator: Operator, left: *const Expr, left_span: Span, right: *const tree.Expr, span: Span) Error!*const Expr {
    if (operator == .@"==" or operator == .@"!=") {
        const other = try values.settled(body, right, left.type);
        return body.expr(try body.plain(.boolean), .{ .two = .{ .operator = operator, .left = left, .right = other } });
    }
    const name = @tagName(operator);
    const found = try members.find(body.checker, left.type, name);
    if (found == null or found.? != .member) return body.fail(span, "{f} has no {s}", .{ left.type, name });
    return calls.onValue(body, found.?.member, left, left_span, &.{.{ .name = null, .value = right }}, null, span);
}

fn combine(body: *Body, operator: Operator, left: *const Expr, right: *const Expr, right_span: Span, span: Span) Error!*const Expr {
    return switch (operator) {
        .@"==", .@"!=" => equal(body, operator, left, right, right_span, span),
        .@"<", .@">", .@"<=", .@">=" => ordered(body, operator, left, right, right_span, span),
        .@"..<", .@"..=" => range(body, operator, left, right, right_span, span),
        .@"+", .@"-", .@"*", .@"/", .@"%", .@"+%", .@"-%", .@"*%", .@"&", .@"|", .@"^", .@"<<", .@">>" => calculated(body, operator, left, right, right_span, span),
        .@"&&", .@"||" => unreachable,
    };
}

fn equal(body: *Body, operator: Operator, left: *const Expr, right: *const Expr, right_span: Span, span: Span) Error!*const Expr {
    const cannot = left.type.is == .function or left.type.is == .interface or left.type.is == .nothing;
    if (cannot) return body.fail(span, "two of {f} cannot be compared", .{left.type});

    const same = try alike(body, left, right, right_span, span);
    return body.expr(try body.plain(.boolean), .{ .two = .{ .operator = operator, .left = same[0], .right = same[1] } });
}

fn ordered(body: *Body, operator: Operator, left: *const Expr, right: *const Expr, right_span: Span, span: Span) Error!*const Expr {
    const same = try alike(body, left, right, right_span, span);
    if (!same[0].type.hasOrder()) return body.fail(span, "{f} has no order", .{same[0].type});
    return body.expr(try body.plain(.boolean), .{ .two = .{ .operator = operator, .left = same[0], .right = same[1] } });
}

fn range(body: *Body, operator: Operator, left: *const Expr, right: *const Expr, right_span: Span, span: Span) Error!*const Expr {
    const same = try alike(body, left, right, right_span, span);
    const type_ = same[0].type;
    const counts = type_.is == .letter or (type_.is == .number and type_.is.number.whole and type_.is.number.wide == 1);
    if (!counts) return body.fail(span, "a range counts whole numbers or letters, not {f}", .{type_});
    return body.expr(try body.plain(.{ .range = type_ }), .{ .range = .{ .from = same[0], .to = same[1], .reached = operator == .@"..=" } });
}

/// Both as the type that holds the values of both.
fn alike(body: *Body, left: *const Expr, right: *const Expr, right_span: Span, span: Span) Error![2]*const Expr {
    if (try fit.tryFit(body, right, left.type, span)) |fitting| return .{ left, fitting };
    if (try fit.tryFit(body, left, right.type, span)) |fitting| return .{ fitting, right };
    return body.fail(right_span, "wanted {f}, found {f}", .{ left.type, right.type });
}

fn calculated(body: *Body, operator: Operator, of: *const Expr, with: *const Expr, right_span: Span, span: Span) Error!*const Expr {
    const joins = operator == .@"+" and (of.type.is == .text or with.type.is == .text) and isWritten(of) and isWritten(with);
    if (joins) return body.expr(try body.plain(.text), .{ .join = try body.checker.arena.dupe(*const Expr, &.{ of, with }) });

    if (operator == .@"+" and of.type.is == .list) {
        const more = try fit.fit(body, with, of.type, right_span);
        return body.expr(of.type, .{ .join = try body.checker.arena.dupe(*const Expr, &.{ of, more }) });
    }

    const left = try sideBySide(body, of, span);
    const right = try sideBySide(body, with, right_span);
    for ([_]*const Expr{ left, right }) |side| if (side.type.is == .maybe) {
        return body.fail(span, "{f} may be missing. Say what counts then, as in (a ?? 0), or ask first: if let there = a", .{side.type});
    };
    if (left.type.is == .text) return body.fail(right_span, "wanted string, found {f}. A text takes in any value: \"{{price}} EGP\"", .{right.type});
    if (left.type.is == .letter) return body.fail(span, "a letter is no number, but int(letter) is one, and char(number) the way back", .{});
    const first = left.type.number() orelse return body.fail(span, "{f} has no {t}", .{ left.type, operator });
    const second = right.type.number() orelse return body.fail(right_span, "wanted a number, found {f}", .{right.type});
    const wide = @max(first.wide, second.wide);
    const scales = operator == .@"*" or operator == .@"/" or operator == .@"*%";
    const goes_together = first.wide == second.wide or (scales and @min(first.wide, second.wide) == 1);
    if (!goes_together) return body.fail(right_span, "wanted {f}, found {f}", .{ left.type, right.type });

    const plain_first = first.with(.none).sideBySide(wide);
    const plain_second = second.with(.none).sideBySide(wide);
    const kind = if (plain_first.takes(plain_second))
        plain_first
    else if (plain_second.takes(plain_first))
        plain_second
    else
        return body.fail(right_span, "{f} and {f} do not go together. Turn one into the other first", .{ left.type, right.type });

    const arena = body.checker.arena;
    const unit = switch (operator) {
        .@"*", .@"*%" => try first.unit.times(arena, second.unit),
        .@"/" => try first.unit.per(arena, second.unit),
        .@"<<", .@">>" => first.unit,
        else => if (first.unit.eql(second.unit)) first.unit else return body.fail(right_span, "wanted {f}, found {f}", .{ left.type, right.type }),
    };
    const only_whole = switch (operator) {
        .@"&", .@"|", .@"^", .@"<<", .@">>", .@"+%", .@"-%", .@"*%" => true,
        else => false,
    };
    if (only_whole and !kind.whole) return body.fail(span, "{t} is for whole numbers", .{operator});

    const type_ = try body.checker.types.number(kind.with(unit));
    if (knownResult(operator, left, right)) |known| {
        if (!kind.canHold(known)) return body.fail(span, "{d} does not fit into {f}", .{ known, type_ });
        if (kind.whole) return body.expr(type_, .{ .whole = known });
    }
    return body.expr(type_, .{ .two = .{
        .operator = operator,
        .left = try asKind(body, left, first, kind),
        .right = try asKind(body, right, second, kind),
    } });
}

/// `(1, 2, 3) * 2` calculates with all three.
pub fn sideBySide(body: *Body, value: *const Expr, span: Span) Error!*const Expr {
    if (value.type.is != .tuple) return value;
    const parts = value.type.is.tuple;
    if (parts.len < 2 or parts.len > 4) return value;

    var widest = parts[0].type.number() orelse return value;
    for (parts[1..]) |part| {
        const number = part.type.number() orelse return value;
        if (!widest.takes(number)) widest = number;
    }
    if (widest.wide > 1) return value;
    const vector = try body.checker.types.number(widest.sideBySide(@intCast(parts.len)));
    return try fit.tryFit(body, value, vector, span) orelse value;
}

/// Of two numbers that are written out.
fn knownResult(operator: Operator, left: *const Expr, right: *const Expr) ?i128 {
    if (left.is != .whole or right.is != .whole) return null;
    return switch (operator) {
        .@"+" => left.is.whole + right.is.whole,
        .@"-" => left.is.whole - right.is.whole,
        .@"*" => left.is.whole * right.is.whole,
        else => null,
    };
}

fn isWritten(value: *const Expr) bool {
    return value.type.is == .text or value.type.is == .letter;
}

/// Changes the size, and keeps what it counts.
fn asKind(body: *Body, value: *const Expr, number: Number, kind: Number) Error!*const Expr {
    if (number.sameKind(kind)) return value;
    return body.expr(try body.checker.types.number(kind.with(number.unit)), .{ .convert = value });
}
