//! Values that are written out: numbers, texts, tuples, lists and maps.
const std = @import("std");
const tree = @import("../tree.zig");
const units = @import("units.zig");
const values = @import("values.zig");
const Open = @import("matches.zig").Open;
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Exact = @import("exact.zig").Exact;
const Expr = @import("code.zig").Expr;
const Number = @import("number.zig").Number;
const fit = @import("fit.zig").fit;
const tryFit = @import("fit.zig").tryFit;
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
    if (unit.len > 0) return measured(body, try .of(body.checker.arena, value), unit, wanted, span);

    const number = wantedNumber(wanted) orelse Number.int;
    if (number.wide > 1) return everywhere(body, number, whole, .{ body, value, unit }, span);
    const lacks_unit = value != 0 and !number.unit.isNone();
    if (lacks_unit) return body.fail(span, "wanted {f}, so this needs a unit", .{number});
    if (!number.canHold(value)) return body.fail(span, "{d} does not fit into {f}", .{ value, number });
    const type_ = try body.checker.types.number(number);
    if (number.whole) return body.expr(type_, .{ .whole = value });
    return body.expr(type_, .{ .decimal = try rounded(body, try .of(body.checker.arena, value), number) });
}

pub fn decimal(body: *Body, digits: []const u8, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    const value: Exact = try .read(body.checker.arena, digits);
    if (unit.len > 0) return measured(body, value, unit, wanted, span);

    const asked = wantedNumber(wanted) orelse Number.float;
    if (asked.wide > 1) return everywhere(body, asked, decimal, .{ body, digits, unit }, span);
    const number = if (asked.whole) Number.float else asked;
    const lacks_unit = !value.top.eqlZero() and !number.unit.isNone();
    if (lacks_unit) return body.fail(span, "wanted {f}, so this needs a unit", .{number});
    return body.expr(try body.checker.types.number(number), .{ .decimal = try rounded(body, value, number) });
}

/// Once, to what will hold it.
fn rounded(body: *Body, value: Exact, number: Number) Error!f64 {
    const arena = body.checker.arena;
    return if (number.bits == 32) try value.nearest(arena, f32) else try value.nearest(arena, f64);
}

/// `let place: vec3<m> = 0` has it in every part.
fn everywhere(body: *Body, number: Number, comptime of: anytype, given: anytype, span: Span) Error!*const Expr {
    const part = try body.checker.types.number(number.part());
    const value = try @call(.auto, of, given ++ .{ part, span });
    const number_of_value = value.type.number().?.sideBySide(number.wide);
    return body.expr(try body.checker.types.number(number_of_value), .{ .fill = value });
}

/// `5ms` is 0.005 of a second.
fn measured(body: *Body, value: Exact, unit: []const u8, wanted: ?*const Type, span: Span) Error!*const Expr {
    const measure = try units.called(body.checker, body.scope, unit, span);
    const own = measure.number();
    const asked = wantedNumber(wanted) orelse own;
    const is_everywhere = asked.wide > 1 and asked.unit.eql(own.unit);
    if (is_everywhere) return everywhere(body, asked, measured, .{ body, value, unit }, span);
    // Next to a `f32<m>`, `2s` is a `f32<s>`.
    const number = if (asked.whole == own.whole) asked.part().with(own.unit) else own;
    const type_ = try body.checker.types.number(number);

    const amount = try value.times(body.checker.arena, measure.factor);
    if (!own.whole) return body.expr(type_, .{ .decimal = try rounded(body, amount, number) });
    if (!amount.isWhole()) return body.fail(span, "{f} is only counted whole", .{own.unit});
    const count = amount.whole() orelse return body.fail(span, "this number is too big", .{});
    if (!number.canHold(count)) return body.fail(span, "{d} does not fit into {f}", .{ count, number });
    return body.expr(type_, .{ .whole = count });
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
    const number: ?Number = if (like) |type_| type_.number() else null;
    const is_vector = number != null and number.?.wide > 1;
    if (is_vector and body.insists) return vector(body, written, number.?, span);

    const part_of_vector = if (is_vector) try body.checker.types.number(number.?.part()) else null;
    const like_parts = if (like != null and like.?.is == .tuple and like.?.is.tuple.len == written.len) like.?.is.tuple else null;
    const parts = try body.checker.arena.alloc(Type.Part, written.len);
    const items = try body.checker.arena.alloc(*const Expr, written.len);
    for (written, parts, items, 0..) |argument, *part, *item, i| {
        item.* = try values.within(body, argument.value, if (like_parts) |known| known[i].type else part_of_vector);
        const own_name = if (argument.name) |name| name.text else null;
        part.* = .{ .name = own_name orelse if (like_parts) |known| known[i].name else null, .type = item.*.type };
    }
    const made = try body.expr(try body.plain(.{ .tuple = parts }), .{ .make = items });
    return if (is_vector) try tryFit(body, made, like.?, span) orelse made else made;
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
    if (try bare(body, written, unit, span)) |value| return value;

    const measure = try units.called(body.checker, body.scope, unit, span);
    const own = measure.number();
    const type_ = try body.checker.types.number(own);
    const value = try values.settled(body, written, try body.checker.types.number(own.with(.none)));

    // `(n)cm` is `n / 100`, because that is rounded once, and 0.01 would be rounded before.
    const count_top = measure.factor.top.toInt(u53) catch null;
    const count_bottom = measure.factor.bottom.toInt(u53) catch null;
    if (own.whole and count_bottom != 1) return body.fail(span, "{f} is only counted whole", .{own.unit});
    if (count_top == null or count_bottom == null) return by(body, value, .@"*", .{ .decimal = try rounded(body, measure.factor, own) }, type_);

    const larger = if (count_top == 1) value else try by(body, value, .@"*", .{ .whole = count_top.? }, type_);
    return if (count_bottom == 1 and count_top != 1) larger else by(body, larger, .@"/", .{ .whole = count_bottom.? }, type_);
}

/// `(9, 70)mm` has numbers in it that are as exact as `9mm`.
fn bare(body: *Body, written: *const tree.Expr, unit: []const u8, span: Span) Error!?*const Expr {
    if (values.inBrackets(written)) |inner| return bare(body, inner, unit, span);
    const arena = body.checker.arena;
    return switch (written.is) {
        .whole => |of| if (of.unit.len == 0) try measured(body, try .of(arena, of.value), unit, null, span) else null,
        .decimal => |of| if (of.unit.len == 0) try measured(body, try .read(arena, of.digits), unit, null, span) else null,
        .minus => |of| try values.negative(body, try bare(body, of, unit, span) orelse return null, span),
        else => null,
    };
}

fn by(body: *Body, value: *const Expr, operator: tree.Operator, count: Expr.Is, type_: *const Type) Error!*const Expr {
    return body.expr(type_, .{ .two = .{ .operator = operator, .left = value, .right = try body.expr(type_, count) } });
}

/// The type that all of them become, `float` for `0` and `0.25`. Nothing when there are none.
fn allAlike(body: *Body, written: []const *const tree.Expr, found: []*const Expr, wanted: ?*const Type) Error!?*const Type {
    if (wanted != null and body.insists) {
        for (written, found) |each, *value| value.* = try values.settled(body, each, wanted);
        return wanted;
    }

    var common: ?*const Expr = null;
    var has_null = false;
    for (written, found) |each, *value| {
        value.* = try values.adapted(body, each, if (wanted == null and common != null) common.?.type else wanted);
        if (value.*.type.is == .null) {
            has_null = true;
            continue;
        }
        const before = common orelse {
            common = value.*;
            continue;
        };
        const type_ = try values.commonType(body, before, value.*, each.span);
        common = if (type_ == before.type) before else try tryFit(body, before, type_, each.span) orelse before;
    }
    if (written.len == 0) return null;
    const present = if (common) |value| value.type else found[0].type;
    const type_ = if (has_null and common != null) try body.checker.types.maybe(present) else present;
    for (written, found) |each, *value| value.* = try fit(body, value.*, type_, each.span);
    return type_;
}

pub fn list(body: *Body, written: []const *const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    const like = inside(wanted);
    if (like != null and like.?.isForCases()) return body.fail(span, "each value stands behind its case here, as in [.{s}: ...]", .{firstCase(like.?)});
    const array_size: ?u64 = if (body.insists and like != null and like.?.is == .array) like.?.is.array.size else null;
    if (array_size) |size| if (size != written.len) return body.fail(span, "wanted {d} values, found {d}", .{ size, written.len });

    const known: ?*const Type = if (like) |type_| switch (type_.is) {
        .list => |item| item,
        .array => |array| array.of,
        else => null,
    } else null;
    if (written.len == 0 and known == null) return body.fail(span, "say what is in this list, such as let a: [int] = []", .{});

    const items = try body.checker.arena.alloc(*const Expr, written.len);
    const item_type = try allAlike(body, written, items, known) orelse known.?;
    const type_ = if (array_size) |size|
        try body.plain(.{ .array = .{ .of = item_type, .size = size } })
    else
        try body.checker.types.list(item_type);
    return body.expr(type_, .{ .list = items });
}

/// `[0; 100]`. The value is worked out once, and then copied.
pub fn repeated(body: *Body, written: *const tree.Expr, count: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const like = inside(wanted);
    if (like != null and like.?.isForCases()) return body.fail(count.span, "{f} says how many there are, so the value stands alone", .{like.?});
    if (body.insists and like != null and like.?.is == .array) return repeatedIn(body, written, count, like.?);

    const known = if (like != null and like.?.is == .list) like.?.is.list else null;
    const value = try values.within(body, written, known);
    if (value.type.is == .null) return body.fail(written.span, "say what is in this list, such as let a: [int?] = [null; 10]", .{});
    const times = try values.settled(body, count, try body.plain(.{ .number = .int }));
    return body.expr(try body.checker.types.list(value.type), .{ .repeated = .{ .value = value, .count = times } });
}

fn repeatedIn(body: *Body, written: *const tree.Expr, count: *const tree.Expr, type_: *const Type) Error!*const Expr {
    const size = type_.is.array.size;
    const times = try values.settled(body, count, try body.plain(.{ .number = .int }));
    if (times.is != .whole or times.is.whole != size) return body.fail(count.span, "wanted {d}, because this is a {f}", .{ size, type_ });
    return body.expr(type_, .{ .fill = try values.settled(body, written, type_.is.array.of) });
}

pub fn map(body: *Body, written: []const [2]*const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    const like = inside(wanted);
    if (like != null and like.?.isForCases()) return forCases(body, written, like.?, span);
    const known = if (like != null and like.?.is == .map) like else null;
    if (written.len == 0 and known == null) return body.fail(span, "say what is in this map, such as let a: [string: int] = [:]", .{});

    const arena = body.checker.arena;
    const written_keys = try arena.alloc(*const tree.Expr, written.len);
    const written_values = try arena.alloc(*const tree.Expr, written.len);
    for (written, written_keys, written_values) |each, *key, *value| key.*, value.* = each;

    const keys = try arena.alloc(*const Expr, written.len);
    const contents = try arena.alloc(*const Expr, written.len);
    const from = try allAlike(body, written_keys, keys, if (known) |type_| type_.is.map.from else null) orelse known.?.is.map.from;
    const to = try allAlike(body, written_values, contents, if (known) |type_| type_.is.map.to else null) orelse known.?.is.map.to;

    const pairs = try arena.alloc([2]*const Expr, written.len);
    for (pairs, keys, contents) |*pair, key, value| pair.* = .{ key, value };
    return body.expr(try body.plain(.{ .map = .{ .from = from, .to = to } }), .{ .map = pairs });
}

fn firstCase(type_: *const Type) []const u8 {
    const cases = type_.is.array.cases.?.is.enumeration.declared.cases;
    return cases[0].name.text;
}

/// `[.left: 1, .right: 2]`, where every case has a value. They are worked out in the order of the cases.
fn forCases(body: *Body, written: []const [2]*const tree.Expr, type_: *const Type, span: Span) Error!*const Expr {
    const array = type_.is.array;
    const cases = array.cases.?.is.enumeration.declared.cases;
    const found = try body.checker.arena.alloc(?*const tree.Expr, cases.len);
    @memset(found, null);
    for (written) |pair| {
        const key = try values.settled(body, pair[0], array.cases);
        if (key.is != .case) return body.fail(pair[0].span, "wanted the name of a case, as in .{s}", .{firstCase(type_)});
        const place = &found[key.is.case.index];
        if (place.* != null) return body.fail(pair[0].span, "{s} has a value already", .{cases[key.is.case.index].name.text});
        place.* = pair[1];
    }

    var open: Open = .{};
    for (cases, found) |case, value| if (value == null) try open.names.append(body.checker.arena, case.name.text);
    if (open.names.items.len > 0) return body.fail(span, "{f} no value", .{open});

    const items = try body.checker.arena.alloc(*const Expr, cases.len);
    for (items, found) |*item, value| item.* = try values.settled(body, value.?, array.of);
    return body.expr(type_, .{ .list = items });
}
