//! Turns a value into another type, where that needs no asking.
const std = @import("std");
const interfaces = @import("interfaces.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Module = @import("modules.zig").Module;
const Number = @import("number.zig").Number;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub fn fit(body: *Body, value: *const Expr, to: *const Type, span: Span) Error!*const Expr {
    if (try tryFit(body, value, to, span)) |fitting| return fitting;
    const one = declaredWith(to);
    const other = declaredWith(value.type);
    const share_a_name = one != null and other != null and std.mem.eql(u8, to.name, value.type.name);
    if (share_a_name) return body.fail(span, "wanted the {f} from {s}, found the one from {s}", .{ to, one.?.name, other.?.name });
    return body.fail(span, "wanted {f}, found {f}{s}", .{ to, value.type, wayBetween(value.type, to) });
}

/// What to write, when there is a usual way from one to the other.
fn wayBetween(from: *const Type, to: *const Type) []const u8 {
    if (from.is == .maybe and from.is.maybe == to) return ". Say what it is when it is missing, as in (a ?? b), or ask first: if let there = a";
    if (to.is == .text) return switch (from.is) {
        .number, .letter, .boolean => ". \"{value}\" is a text",
        .list => |of| if (of.is == .letter or isByte(of)) ". string(value) is a text" else "",
        else => "",
    };
    if (from.is == .text and to.is == .list) {
        if (to.is.list.is == .letter) return ". A text has .letters";
        if (isByte(to.is.list)) return ". A text has .bytes";
    }
    const is_cut_off = from.is == .number and to.is == .number and to.is.number.whole and !from.is.number.whole and from.is.number.wide == to.is.number.wide;
    return if (is_cut_off) ". Say how: floor( ), ceil( ) or round( )" else "";
}

fn isByte(type_: *const Type) bool {
    return type_.is == .number and type_.is.number.whole and type_.is.number.bits == 8;
}

/// Where somebody gave the type its name.
fn declaredWith(type_: *const Type) ?*const Module {
    return switch (type_.is) {
        inline .structure, .enumeration, .interface, .thing, .kind => |declared| declared.scope.module,
        else => null,
    };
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
        .list => |of| {
            const items = if (value.is == .list) try allFit(body, value.is.list, of, span) else null;
            return if (items) |fitting| try body.expr(to, .{ .list = fitting }) else null;
        },
        .array => |array| {
            const has_all = value.is == .list and value.is.list.len == array.size and array.cases == null;
            const items = if (has_all) try allFit(body, value.is.list, array.of, span) else null;
            return if (items) |fitting| try body.expr(to, .{ .list = fitting }) else null;
        },
        .tuple => |parts| return writtenAs(body, value, parts, to, span),
        else => return null,
    }
}

/// `[1, 2]` is a `[float]` as long as it is only written out. A list that is there already would have to be copied.
fn allFit(body: *Body, items: []const *const Expr, to: *const Type, span: Span) Error!?[]const *const Expr {
    const fitting = try body.checker.arena.alloc(*const Expr, items.len);
    for (items, fitting) |item, *each| each.* = try tryFit(body, item, to, span) orelse return null;
    return fitting;
}

/// `(1, 2)` is a `(float, float)`, just the same.
fn writtenAs(body: *Body, value: *const Expr, parts: []const Type.Part, to: *const Type, span: Span) Error!?*const Expr {
    const is_written = value.is == .make and value.type.is == .tuple and value.is.make.len == parts.len;
    if (!is_written) return null;

    const fitting = try body.checker.arena.alloc(*const Expr, parts.len);
    for (value.type.is.tuple, value.is.make, parts, fitting) |own, item, part, *each| {
        const is_called_the_same = own.name == null or (part.name != null and std.mem.eql(u8, own.name.?, part.name.?));
        if (!is_called_the_same) return null;
        each.* = try tryFit(body, item, part.type, span) orelse return null;
    }
    return try body.expr(to, .{ .make = fitting });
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
