//! Reads values that stand on their own: numbers, texts, names, and what is in brackets.
const std = @import("std");
const tree = @import("../tree.zig");
const types = @import("types.zig");
const texts = @import("texts.zig");
const matches = @import("matches.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Token = @import("reader.zig").Token;
const isBig = @import("reader.zig").isBig;
const Expr = tree.Expr;
const node = expressions.node;

pub fn value(reader: *Reader) Error!*const Expr {
    const token = reader.now();
    const from = token.span.from;
    switch (token.tag) {
        .number, .text, .long_text, .letter, .true, .false, .null, .self => {
            _ = reader.take();
            return node(reader, from, try literal(reader, token));
        },
        .@"." => {
            _ = reader.take();
            const name = try reader.anyName();
            return node(reader, from, .{ .case = name.text });
        },
        .@"(" => {
            _ = reader.take();
            const values = try reader.list(tree.Argument, .@")", expressions.argument);
            if (values.len == 0) return reader.refuse(from, "nothing between ( )");
            return node(reader, from, .{ .tuple = .{ .values = values, .unit = try unit(reader) } });
        },
        .@"[" => return listOrMap(reader),
        .name => {
            if (matches.atMatch(reader)) return matches.match(reader);
            const name = try reader.name();
            return node(reader, from, .{ .name = .{ .text = name.text, .types = try givenTypes(reader, name) } });
        },
        .@"{" => if (reader.position > 0 and reader.before().tag == .@"try") {
            return reader.refuse(from, "try stands right before what may fail, as in try read(path), and catch why { ... } behind it");
        } else return reader.refuse(from, "a value does not begin with {. A map is written [key: value], and an empty one [:]"),
        .@"fn", .@"|" => return reader.refuse(from, "a function without a name is written n => n + 1, or (a, b) => a + b"),
        .@"/" => return reader.refuse(from, "a comment begins with //, and goes to the end of the line"),
        else => return reader.fail("wanted a value"),
    }
}

/// What a single token says.
fn literal(reader: *Reader, token: Token) Error!Expr.Is {
    return switch (token.tag) {
        .number => number(reader, token),
        .text, .long_text => .{ .text = try texts.pieces(reader, token) },
        .letter => .{ .letter = try texts.letter(reader, token) },
        .true => .{ .boolean = true },
        .false => .{ .boolean = false },
        .null => .null,
        .self => .self,
        else => unreachable,
    };
}

/// Types have capital letters and values do not, so `Ring<u8, 64>()` is never a comparison.
pub fn givenTypes(reader: *Reader, name: tree.Name) Error![]const tree.Type.Of {
    const has_types = isBig(name.text) and reader.at(.@"<") and reader.touches();
    return if (has_types) types.given(reader) else &.{};
}

/// The unit that touches the end of a bracket: `(1, 2)m/s`.
fn unit(reader: *Reader) Error![]const u8 {
    if (!reader.at(.name) or !reader.touches()) return "";
    const from = reader.takeAs(.unit).span.from;
    while (goesOnWithUnit(reader)) {
        _ = reader.take();
        _ = reader.take();
    }
    return reader.source.cut(reader.since(from));
}

fn goesOnWithUnit(reader: *const Reader) bool {
    const at_sign = reader.touches() and reader.atAny(&.{ .@"/", .@"*" });
    return at_sign and reader.next().tag == .name and reader.nextTouches();
}

fn number(reader: *Reader, token: Token) Error!Expr.Is {
    const text = reader.textOf(token);
    const base: u8 = if (std.mem.startsWith(u8, text, "0x")) 16 else if (std.mem.startsWith(u8, text, "0b")) 2 else 10;
    const parts = try numberParts(reader.arena, text, base);
    if (parts.is_whole) {
        const whole = std.fmt.parseInt(u64, parts.digits, base) catch |failure| return switch (failure) {
            error.Overflow => reader.refuse(token.span.from, "this number is too big"),
            error.InvalidCharacter => reader.refuse(token.span.from, "this is not a number"),
        };
        return .{ .whole = .{ .value = whole, .unit = parts.unit } };
    }

    const near = std.fmt.parseFloat(f64, parts.digits) catch return reader.refuse(token.span.from, "this is not a number");
    if (!std.math.isFinite(near)) return reader.refuse(token.span.from, "this number is too big");
    const is_nothing = std.mem.indexOfAny(u8, std.mem.sliceTo(parts.digits, 'e'), "123456789") == null;
    if (near == 0 and !is_nothing) return reader.refuse(token.span.from, "this number is too small");
    return .{ .decimal = .{ .digits = parts.digits, .unit = parts.unit } };
}

/// `digits` has no `_`, and no `0x` before it.
const NumberParts = struct { digits: []const u8, is_whole: bool, unit: []const u8 };

fn numberParts(arena: std.mem.Allocator, text: []const u8, base: u8) error{OutOfMemory}!NumberParts {
    var digits: std.ArrayList(u8) = .empty;
    var is_whole = true;
    var i: usize = if (base == 10) 0 else 2;
    while (i < text.len) : (i += 1) {
        const byte = text[i];
        if (byte == '_') continue;

        const is_digit = if (base == 16) std.ascii.isHex(byte) else std.ascii.isDigit(byte);
        const is_exponent = base == 10 and byte == 'e' and beginsExponent(text[i + 1 ..]);
        if (!is_digit and !is_exponent and byte != '.') break;

        try digits.append(arena, byte);
        if (!is_digit) is_whole = false;
        if (is_exponent) {
            i += 1;
            try digits.append(arena, text[i]);
        }
    }
    return .{ .digits = digits.items, .is_whole = is_whole, .unit = text[i..] };
}

fn beginsExponent(after: []const u8) bool {
    return after.len > 0 and (std.ascii.isDigit(after[0]) or after[0] == '-' or after[0] == '+');
}

/// A list has only keys, and a single one may say how often it is there.
const Entry = struct { key: *const Expr, value: ?*const Expr = null, count: ?*const Expr = null };

fn listOrMap(reader: *Reader) Error!*const Expr {
    const from = reader.take().span.from;
    if (reader.eat(.@":")) {
        try reader.need(.@"]");
        return node(reader, from, .{ .map = &.{} });
    }

    const entries = try reader.list(Entry, .@"]", entry);
    if (entries.len == 1) if (entries[0].count) |count| return node(reader, from, .{ .repeated = .{ .value = entries[0].key, .count = count } });
    const is_map = entries.len > 0 and entries[0].value != null;
    return node(reader, from, if (is_map) .{ .map = try pairsOf(reader, entries) } else .{ .list = try keysOf(reader, entries) });
}

fn entry(reader: *Reader) Error!Entry {
    const key = try expressions.expression(reader);
    if (reader.eat(.@":")) return .{ .key = key, .value = try expressions.expression(reader) };
    if (reader.eat(.@";")) return .{ .key = key, .count = try expressions.expression(reader) };
    return .{ .key = key };
}

fn pairsOf(reader: *Reader, entries: []const Entry) Error![]const [2]*const Expr {
    const pairs = try reader.arena.alloc([2]*const Expr, entries.len);
    for (entries, pairs) |from, *pair| {
        try standsAlone(reader, from);
        const its_value = from.value orelse
            return reader.mistakes.fail(reader.source, from.key.span, "wanted a value for this as well", .{});
        pair.* = .{ from.key, its_value };
    }
    return pairs;
}

fn keysOf(reader: *Reader, entries: []const Entry) Error![]const *const Expr {
    const keys = try reader.arena.alloc(*const Expr, entries.len);
    for (entries, keys) |from, *key| {
        try standsAlone(reader, from);
        if (from.value) |extra| return reader.mistakes.fail(reader.source, extra.span, "only this one has a value", .{});
        key.* = from.key;
    }
    return keys;
}

fn standsAlone(reader: *Reader, one: Entry) Error!void {
    const count = one.count orelse return;
    return reader.mistakes.fail(reader.source, count.span, "a list like [0; 100] holds only one value, as often as this says", .{});
}
