//! Reads everything that is worked out from values.
const std = @import("std");
const tree = @import("../tree.zig");
const code = @import("code.zig");
const types = @import("types.zig");
const simple = @import("simple.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Tag = @import("reader.zig").Token.Tag;
const Expr = tree.Expr;
const Operator = tree.Operator;

/// Anything that has a value.
pub fn expression(reader: *Reader) Error!*const Expr {
    const depth = reader.depth;
    defer reader.depth = depth;
    try reader.goDeeper();

    const from = reader.now().span.from;
    if (try function(reader)) |found| return found;

    const first = try rest(reader, try operation(reader));
    if (!reader.follows(.@"?")) return first;

    _ = reader.takeAs(.between);
    const yes = try expression(reader);
    if (!reader.at(.@":")) return reader.fail("wanted :");
    _ = reader.takeAs(.between);
    const no = if (code.atLeave(reader)) try leaving(reader) else try expression(reader);
    return node(reader, from, .{ .choice = .{ .condition = first, .yes = yes, .no = no } });
}

/// Between `if` and `{`, where a `{` is never part of the value.
pub fn head(reader: *Reader) Error!*const Expr {
    const was_in_head = reader.in_head;
    reader.in_head = true;
    defer reader.in_head = was_in_head;
    return expression(reader);
}

pub fn argument(reader: *Reader) Error!tree.Argument {
    const has_name = (reader.at(.name) or reader.now().tag.isWord()) and reader.next().tag == .@":";
    if (!has_name) return .{ .name = null, .value = try expression(reader) };

    const name = try reader.anyName();
    try reader.need(.@":");
    return .{ .name = name, .value = try expression(reader) };
}

/// Everything from `from` until here is one expression.
pub fn node(reader: *Reader, from: u32, is: Expr.Is) Error!*const Expr {
    return reader.keep(Expr{ .span = reader.since(from), .is = is });
}

/// `x => x + 1`, `(a, b) => { ... }`
fn function(reader: *Reader) Error!?*const Expr {
    const from = reader.now().span.from;
    var receives: []const tree.Name = undefined;
    if (reader.at(.name) and reader.next().tag == .@"=>") {
        receives = try reader.arena.dupe(tree.Name, &.{try reader.name()});
    } else if (reader.at(.@"(") and isFunction(reader)) {
        _ = reader.take();
        receives = try reader.list(tree.Name, .@")", Reader.name);
    } else {
        if (hasTypes(reader)) return reader.refuse(from, "what a function receives has no types here. They stand where it goes: let isBig: fn(int) -> bool = n => n > 9");
        return null;
    }

    try reader.need(.@"=>");
    return try node(reader, from, .{ .function = .{ .receives = receives, .body = try code.shortBody(reader) } });
}

/// `(n: int) => ...`
fn hasTypes(reader: *const Reader) bool {
    if (!reader.at(.@"(") or reader.next().tag != .name or reader.tokens[reader.position + 2].tag != .@":") return false;
    var i = reader.position + 3;
    while (reader.tokens[i].tag != .@")") : (i += 1) if (reader.tokens[i].tag == .end or reader.tokens[i].tag == .@"(") return false;
    return reader.tokens[i + 1].tag == .@"=>";
}

/// Whether the bracket that opens here holds only names, and `=>` comes after it.
fn isFunction(reader: *const Reader) bool {
    var i = reader.position + 1;
    while (reader.tokens[i].tag == .name or reader.tokens[i].tag == .@",") i += 1;
    return reader.tokens[i].tag == .@")" and reader.tokens[i + 1].tag == .@"=>";
}

/// `a ?? b`, `a ?? { ... }`, `a catch b`, `a catch why { ... }` and `a catch why => b`, any number of them.
pub fn rest(reader: *Reader, first: *const Expr) Error!*const Expr {
    return restBefore(reader, first, .anything);
}

/// `=>` ends a question in a `match`, and otherwise it may belong to the value.
pub fn restBefore(reader: *Reader, first: *const Expr, what: enum { anything, arrow }) Error!*const Expr {
    const depth = reader.depth;
    defer reader.depth = depth;

    var value = first;
    while (reader.follows(.@"??") or reader.follows(.@"catch")) {
        try reader.goDeeper();
        const is_missing = reader.take().tag == .@"??";
        const has_short_body = what == .anything and reader.next().tag == .@"=>";
        const has_name = reader.at(.name) and (reader.next().tag == .@"{" or has_short_body);
        const mistake = if (has_name and !is_missing and !reader.in_head) try reader.name() else null;
        if (mistake != null and has_short_body) try reader.need(.@"=>");
        const then: tree.Body = if (reader.at(.@"{"))
            .{ .block = try code.body(reader) }
        else if (code.atLeave(reader))
            .{ .value = try leaving(reader) }
        else
            .{ .value = try operation(reader) };

        value = try node(reader, first.span.from, if (is_missing)
            .{ .missing = .{ .of = value, .then = then } }
        else
            .{ .failed = .{ .of = value, .mistake = mistake, .then = then } });
    }
    return value;
}

pub fn leaving(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const leave = try code.leave(reader);
    return node(reader, from, .{ .leave = leave });
}

/// What binds the least comes first.
const levels = [_][]const Operator{
    &.{.@"||"},
    &.{.@"&&"},
    &.{ .@"==", .@"!=", .@"<", .@">", .@"<=", .@">=" },
    &.{ .@"..<", .@"..=" },
    &.{ .@"+", .@"-", .@"|", .@"^", .@"+%", .@"-%" },
    &.{ .@"*", .@"*%", .@"/", .@"%", .@"&", .@"<<", .@">>" },
};
const comparing = 2;
const ranging = 3;

/// Values with signs between them: `a + b * c`.
pub fn operation(reader: *Reader) Error!*const Expr {
    return operationOf(reader, 0);
}

fn operationOf(reader: *Reader, level: usize) Error!*const Expr {
    if (level == levels.len) return single(reader);

    const depth = reader.depth;
    defer reader.depth = depth;

    const from = reader.now().span.from;
    var left = try operationOf(reader, level + 1);
    var count: usize = 0;
    while (atOperator(reader)) |operator| {
        if (std.mem.indexOfScalar(Operator, levels[level], operator) == null) break;
        try reader.goDeeper();
        count += 1;
        if (count > 1 and level == comparing) return reader.fail("two comparisons in a row. Join them with &&");
        if (count > 1 and level == ranging) return reader.fail("a range has one beginning and one end");

        const sign = reader.position;
        _ = reader.takeAs(.between);
        if (operator == .@">>") _ = reader.takeAs(.between);
        const right = try operationOf(reader, level + 1);
        // `0..<10`, but `top - 3 ..< top`.
        if (level == ranging and left.is != .two and right.is != .two) reader.tokens[sign].role = .usual;
        left = try node(reader, from, .{ .two = .{ .operator = operator, .left = left, .right = right } });
    }

    if (reader.follows(.@"..")) return reader.fail("say ..< to stop before the end, or ..= to reach it");
    return left;
}

/// The sign between two values, if one stands here.
pub fn atOperator(reader: *const Reader) ?Operator {
    if (!reader.goesOn()) return null;

    // `>>` is not a sign of its own, because of `[string: Ring<Ring<int>>]`.
    const is_shift = reader.at(.@">") and reader.next().tag == .@">" and reader.nextTouches();
    if (is_shift) return .@">>";
    return std.meta.stringToEnum(Operator, @tagName(reader.now().tag));
}

/// A value with everything that hangs on it: `!list[3].isEmpty`.
pub fn single(reader: *Reader) Error!*const Expr {
    const depth = reader.depth;
    defer reader.depth = depth;
    try reader.goDeeper();

    const from = reader.now().span.from;
    switch (reader.now().tag) {
        inline .@"!", .@"-", .@"~", .@"&" => |tag| {
            _ = reader.take();
            const of = try single(reader);
            return node(reader, from, @unionInit(Expr.Is, prefixName(tag), of));
        },
        // One of them is enough for everything after it.
        inline .@"try", .wait => |tag| {
            _ = reader.take();
            return node(reader, from, @unionInit(Expr.Is, @tagName(tag), try operation(reader)));
        },
        else => {},
    }

    var value = try simple.value(reader);
    while (try hanging(reader, value)) |is| {
        try reader.goDeeper();
        value = try node(reader, from, is);
    }
    return value;
}

/// What the tree calls a sign or word that stands before a value.
fn prefixName(comptime tag: Tag) []const u8 {
    return switch (tag) {
        .@"!" => "not",
        .@"-" => "minus",
        .@"~" => "flip",
        .@"&" => "lend",
        else => @tagName(tag),
    };
}

/// One more thing after `of`: `.name`, `(...)`, `[...]` or `as? T`.
fn hanging(reader: *Reader, of: *const Expr) Error!?Expr.Is {
    if (reader.at(.@".") or reader.at(.@"?.")) {
        const maybe = reader.take().tag == .@"?.";
        if (reader.at(.number)) return reader.refuse(reader.now().span.from, "the parts of a tuple have no numbers. Take it apart: let first, second = ...");
        const name = try reader.anyName();
        return .{ .member = .{ .of = of, .name = name, .types = try simple.givenTypes(reader, name), .maybe = maybe } };
    }
    if (reader.follows(.@"(")) {
        _ = reader.take();
        return .{ .call = .{ .of = of, .values = try reader.list(tree.Argument, .@")", argument), .contents = null } };
    }
    if (reader.follows(.@"[")) {
        _ = reader.take();
        return .{ .index = .{ .of = of, .values = try reader.list(tree.Argument, .@"]", argument) } };
    }
    if (reader.follows(.as)) {
        _ = reader.take();
        if (!reader.eat(.@"?")) return reader.refuse(of.span.from, "wanted as?, because it may be something else. A number changes with its new type: float(3)");
        return .{ .as = .{ .of = of, .type = try types.plain(reader) } };
    }
    return null;
}
