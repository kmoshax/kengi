//! Values that are written out: numbers, texts, tuples, lists and maps.
const std = @import("std");
const tree = @import("../tree.zig");
const units = @import("units.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Number = @import("number.zig").Number;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

/// What a value is when it neither fails nor misses.
fn inside(wanted: ?*const Type) ?*const Type {
    const type_ = wanted orelse return null;
    const value = if (type_.is == .fails) type_.is.fails.value else type_;
    return value.present();
}

fn wantedNumber(wanted: ?*const Type) ?Number {
    const type_ = inside(wanted) orelse return null;
    return type_.number();
}

/// Without a unit it becomes the number that is wanted, if it can. Only 0 fits every unit.
pub fn whole(body: *Body, value: u64, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (unit.len > 0) return measured(body, @floatFromInt(value), unit, wanted, span);

    const number = wantedNumber(wanted) orelse Number.int;
    if (number.wide > 1) return everywhere(body, number, whole, .{ body, value, unit }, span);
    const lacks_unit = value != 0 and !number.unit.isNone();
    if (lacks_unit) return body.fail(span, "wanted {f}, so this needs a unit", .{number});
    if (!number.canHold(value)) return body.fail(span, "{d} does not fit into {f}", .{ value, number });
    return body.expr(try body.checker.types.number(number), .{ .whole = value });
}

pub fn decimal(body: *Body, value: f64, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (unit.len > 0) return measured(body, value, unit, wanted, span);

    const asked = wantedNumber(wanted) orelse Number.float;
    if (asked.wide > 1) return everywhere(body, asked, decimal, .{ body, value, unit }, span);
    const number = if (asked.whole) Number.float else asked;
    const lacks_unit = value != 0 and !number.unit.isNone();
    if (lacks_unit) return body.fail(span, "wanted {f}, so this needs a unit", .{number});
    return body.expr(try body.checker.types.number(number), .{ .decimal = value });
}

/// `let place: vec3<m> = 0` has it in every part.
fn everywhere(body: *Body, number: Number, comptime of: anytype, given: anytype, span: Span) Error!*const Expr {
    const part = try body.checker.types.number(number.part());
    const value = try @call(.auto, of, given ++ .{ part, span });
    const number_of_value = value.type.number().?.sideBySide(number.wide);
    return body.expr(try body.checker.types.number(number_of_value), .{ .fill = value });
}

/// `5ms` is 0.005 of a second.
fn measured(body: *Body, value: f64, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    const measure = try units.called(body.checker, body.scope, unit, span);
    const own = measure.number();
    const asked = wantedNumber(wanted);
    if (asked != null and asked.?.wide > 1) return everywhere(body, asked.?, measured, .{ body, value, unit }, span);
    const adapts = asked != null and asked.?.unit.eql(own.unit) and asked.?.whole == own.whole;
    const type_ = try body.checker.types.number(if (adapts) asked.? else own);

    const amount = value * measure.factor;
    if (!own.whole) return body.expr(type_, .{ .decimal = amount });
    if (amount != @trunc(amount)) return body.fail(span, "{f} is only counted whole", .{own.unit});
    return body.expr(type_, .{ .whole = @intFromFloat(amount) });
}

pub fn text(body: *Body, pieces: []const tree.Expr.Piece) Error!*const Expr {
    const type_ = try body.plain(.text);
    if (pieces.len == 0) return body.expr(type_, .{ .text = "" });
    if (pieces.len == 1 and pieces[0] == .text) return body.expr(type_, .{ .text = pieces[0].text });

    const parts = try body.checker.arena.alloc(*const Expr, pieces.len);
    for (pieces, parts) |piece, *part| part.* = switch (piece) {
        .text => |plain| try body.expr(type_, .{ .text = plain }),
        .code => |code| try printable(body, code),
    };
    return body.expr(type_, .{ .join = parts });
}

fn printable(body: *Body, code: *const tree.Expr) Error!*const Expr {
    const value = try values.settled(body, code, null);
    switch (value.type.is) {
        .nothing, .function, .null => return body.fail(code.span, "{f} cannot be printed", .{value.type}),
        else => return value,
    }
}

pub fn tuple(body: *Body, written: []const tree.Argument, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (unit.len > 0) return withUnit(body, written, unit, wanted, span);

    const like = inside(wanted);
    if (like) |type_| if (type_.number()) |number| if (number.wide > 1) return vector(body, written, number, span);
    const like_parts = if (like != null and like.?.is == .tuple and like.?.is.tuple.len == written.len) like.?.is.tuple else null;
    const parts = try body.checker.arena.alloc(Type.Part, written.len);
    const items = try body.checker.arena.alloc(*const Expr, written.len);
    for (written, parts, items, 0..) |argument, *part, *item, i| {
        item.* = try values.settled(body, argument.value, if (like_parts) |known| known[i].type else null);
        const own_name = if (argument.name) |name| name.text else null;
        part.* = .{ .name = own_name orelse if (like_parts) |known| known[i].name else null, .type = item.*.type };
    }
    return body.expr(try body.plain(.{ .tuple = parts }), .{ .make = items });
}

/// `(1, 2, 3)` where a `vec3` is wanted.
fn vector(body: *Body, written: []const tree.Argument, number: Number, span: Span) Error!*const Expr {
    if (written.len != number.wide) return body.fail(span, "wanted {d} numbers, found {d}", .{ number.wide, written.len });

    const part = try body.checker.types.number(number.part());
    const parts = try body.checker.arena.alloc(*const Expr, written.len);
    for (written, parts) |argument, *to| {
        if (argument.name) |name| return body.fail(name.span, "the parts of a vec{d} have no names here", .{number.wide});
        to.* = try values.settled(body, argument.value, part);
    }
    return body.expr(try body.checker.types.number(number), .{ .make = parts });
}

/// `(a + b)m`, and `(1, 2, 3)m` with one unit for all.
fn withUnit(body: *Body, written: []const tree.Argument, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (written.len == 1 and written[0].name == null) return oneWithUnit(body, written[0].value, unit, span);

    const parts = try body.checker.arena.alloc(*const Expr, written.len);
    for (written, parts) |argument, *part| {
        if (argument.name) |name| return body.fail(name.span, "what shares a unit has no names", .{});
        part.* = try oneWithUnit(body, argument.value, unit, argument.value.span);
    }

    const number = parts[0].type.number().?;
    const like = wantedNumber(wanted);
    const is_vector = like != null and like.?.wide == written.len and like.?.unit.eql(number.unit) and like.?.whole == number.whole;
    if (is_vector) {
        const type_ = try body.checker.types.number(number.sideBySide(like.?.wide));
        return body.expr(type_, .{ .make = parts });
    }
    const types = try body.checker.arena.alloc(Type.Part, written.len);
    for (types) |*type_| type_.* = .{ .name = null, .type = parts[0].type };
    return body.expr(try body.plain(.{ .tuple = types }), .{ .make = parts });
}

fn oneWithUnit(body: *Body, written: *const tree.Expr, unit: []const u8, span: Span) Error!*const Expr {
    const measure = try units.called(body.checker, body.scope, unit, span);
    const own = measure.number();
    const plain = try body.checker.types.number(own.with(.none));
    const value = try values.settled(body, written, plain);
    const type_ = try body.checker.types.number(own);

    const factor: Expr.Is = if (own.whole) .{ .whole = @intFromFloat(measure.factor) } else .{ .decimal = measure.factor };
    return body.expr(type_, .{ .two = .{ .operator = .@"*", .left = value, .right = try body.expr(type_, factor) } });
}

pub fn list(body: *Body, written: []const *const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    const like = inside(wanted);
    const array_size: ?u64 = if (like != null and like.?.is == .array) like.?.is.array.size else null;
    if (array_size) |size| if (size != written.len) return body.fail(span, "wanted {d} values, found {d}", .{ size, written.len });

    const known: ?*const Type = if (like) |type_| switch (type_.is) {
        .list => |item| item,
        .array => |array| array.of,
        else => null,
    } else null;
    if (written.len == 0 and known == null) return body.fail(span, "say what is in this list, such as let a: [int] = []", .{});

    const items = try body.checker.arena.alloc(*const Expr, written.len);
    const item_type = known orelse (try values.settled(body, written[0], null)).type;
    for (written, items) |each, *item| item.* = try values.settled(body, each, item_type);

    const type_ = if (array_size) |size|
        try body.plain(.{ .array = .{ .of = item_type, .size = size } })
    else
        try body.checker.types.list(item_type);
    return body.expr(type_, .{ .list = items });
}

pub fn map(body: *Body, written: []const [2]*const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    const like = inside(wanted);
    const known = if (like != null and like.?.is == .map) like else null;
    if (written.len == 0 and known == null) return body.fail(span, "say what is in this map, such as let a: [string: int] = [:]", .{});

    const from = if (known) |type_| type_.is.map.from else (try values.settled(body, written[0][0], null)).type;
    const to = if (known) |type_| type_.is.map.to else (try values.settled(body, written[0][1], null)).type;
    const pairs = try body.checker.arena.alloc([2]*const Expr, written.len);
    for (written, pairs) |each, *pair| {
        pair.* = .{ try values.settled(body, each[0], from), try values.settled(body, each[1], to) };
    }
    return body.expr(try body.plain(.{ .map = .{ .from = from, .to = to } }), .{ .map = pairs });
}
