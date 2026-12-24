//! Reads values and everything that is worked out.
const std = @import("std");
const tree = @import("../tree.zig");
const code = @import("code.zig");
const types = @import("types.zig");
const texts = @import("texts.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Token = @import("reader.zig").Token;
const isBig = @import("reader.zig").isBig;
const Expr = tree.Expr;
const Operator = tree.Operator;

/// Anything that has a value.
pub fn expression(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    if (try function(reader)) |f| return f;
    const e = try rest(reader, try level(reader, 0));
    if (!reader.follows(.@"?")) return e;
    _ = reader.take();
    const yes = try expression(reader);
    try reader.need(.@":");
    return node(reader, from, .{ .choice = .{ .condition = e, .yes = yes, .no = try expression(reader) } });
}

/// Between `if` and `{`, where a `{` is never part of the value.
pub fn head(reader: *Reader) Error!*const Expr {
    const was = reader.head;
    reader.head = true;
    defer reader.head = was;
    return expression(reader);
}

pub fn argument(reader: *Reader) Error!tree.Argument {
    const named = (reader.at(.name) or reader.now().tag.isWord()) and reader.next().tag == .@":";
    const name = if (named) try reader.anyName() else null;
    if (named) try reader.need(.@":");
    return .{ .name = name, .value = try expression(reader) };
}

fn node(reader: *Reader, from: u32, is: Expr.Is) Error!*const Expr {
    return reader.keep(Expr{ .span = reader.since(from), .is = is });
}

/// `x => x + 1`, `(a, b) => { ... }`
fn function(reader: *Reader) Error!?*const Expr {
    const from = reader.now().span.from;
    const names: []const tree.Name = if (reader.at(.name) and reader.next().tag == .@"=>")
        try reader.arena.dupe(tree.Name, &.{try reader.name()})
    else if (reader.at(.@"(") and isFunction(reader)) blk: {
        _ = reader.take();
        break :blk try reader.list(tree.Name, .@")", Reader.name);
    } else return null;
    try reader.need(.@"=>");
    const body: tree.Body = if (reader.at(.@"{")) .{ .block = try code.body(reader) } else .{ .value = try expression(reader) };
    return try node(reader, from, .{ .function = .{ .receives = names, .body = body } });
}

fn isFunction(reader: *const Reader) bool {
    var i = reader.i + 1;
    while (reader.tokens[i].tag == .name or reader.tokens[i].tag == .@",") i += 1;
    return reader.tokens[i].tag == .@")" and reader.tokens[i + 1].tag == .@"=>";
}

/// `a ?? b`, `a ?? { ... }`, `a catch b` and `a catch error { ... }`, any number of them.
pub fn rest(reader: *Reader, first: *const Expr) Error!*const Expr {
    var e = first;
    while (reader.follows(.@"??") or reader.follows(.@"catch")) {
        const missing = reader.take().tag == .@"??";
        const mistake = if (!missing and reader.at(.name) and reader.next().tag == .@"{") try reader.name() else null;
        const then: tree.Body = if (reader.at(.@"{"))
            .{ .block = try code.body(reader) }
        else if (code.atLeave(reader))
            .{ .value = try leaving(reader) }
        else
            .{ .value = try level(reader, 0) };
        e = try node(reader, first.span.from, if (missing)
            .{ .missing = .{ .of = e, .then = then } }
        else
            .{ .failed = .{ .of = e, .mistake = mistake, .then = then } });
    }
    return e;
}

fn leaving(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const l = try code.leave(reader);
    return node(reader, from, .{ .leave = l });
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

fn level(reader: *Reader, n: usize) Error!*const Expr {
    if (n == levels.len) return single(reader);
    const from = reader.now().span.from;
    var a = try level(reader, n + 1);
    var times: usize = 0;
    while (operator(reader)) |o| {
        if (std.mem.indexOfScalar(Operator, levels[n], o) == null) break;
        times += 1;
        if (times > 1 and n == comparing) return reader.fail("two comparisons in a row. Join them with &&");
        if (times > 1 and n == ranging) return reader.fail("a range has one beginning and one end");
        _ = reader.take();
        if (o == .@">>") _ = reader.take();
        const b = try level(reader, n + 1);
        a = try node(reader, from, .{ .two = .{ .operator = o, .a = a, .b = b } });
    }
    if (reader.follows(.@"..")) return reader.fail("say ..< to stop before the end, or ..= to reach it");
    return a;
}

/// The sign between two values, if one stands here.
fn operator(reader: *const Reader) ?Operator {
    if (!reader.sameLine()) return null;
    // `>>` is not a sign of its own, because of `[string: Ring<Ring<int>>]`.
    if (reader.at(.@">") and reader.next().tag == .@">" and reader.next().span.from == reader.now().span.to) return .@">>";
    return std.meta.stringToEnum(Operator, @tagName(reader.now().tag));
}

/// A value with everything that hangs on it: `!list[3].isEmpty`.
pub fn single(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    switch (reader.now().tag) {
        inline .@"!", .@"-", .@"~", .@"&", .@"try", .wait => |tag| {
            _ = reader.take();
            const e = try single(reader);
            const name = switch (tag) {
                .@"!" => "not",
                .@"-" => "minus",
                .@"~" => "flip",
                .@"&" => "lend",
                else => @tagName(tag),
            };
            return node(reader, from, @unionInit(Expr.Is, name, e));
        },
        else => {},
    }
    var e = try primary(reader);
    while (true) {
        if (reader.at(.@".") or reader.at(.@"?.")) {
            const maybe = reader.take().tag == .@"?.";
            const name = try reader.anyName();
            e = try node(reader, from, .{ .member = .{ .of = e, .name = name, .types = try givenTypes(reader, name), .maybe = maybe } });
        } else if (reader.follows(.@"(")) {
            _ = reader.take();
            const values = try reader.list(tree.Argument, .@")", argument);
            e = try node(reader, from, .{ .call = .{ .of = e, .values = values, .contents = null } });
        } else if (reader.follows(.@"[")) {
            _ = reader.take();
            const values = try reader.list(tree.Argument, .@"]", argument);
            e = try node(reader, from, .{ .index = .{ .of = e, .values = values } });
        } else if (reader.follows(.as)) {
            _ = reader.take();
            if (!reader.eat(.@"?")) return reader.fail("wanted as?, because it may be something else");
            e = try node(reader, from, .{ .as = .{ .of = e, .type = try types.plain(reader) } });
        } else return e;
    }
}

/// Types have capital letters and values do not, so `Ring<u8, 64>()` is never a comparison.
fn givenTypes(reader: *Reader, name: tree.Name) Error![]const tree.Type.Of {
    return if (isBig(name.text) and reader.at(.@"<") and reader.touches()) types.given(reader) else &.{};
}

/// `match` is a word only where something to match follows it.
pub fn atMatch(reader: *const Reader) bool {
    return atQuestions(reader) or reader.atWord("match", &.{ .name, .number, .text, .letter, .self, .@"try", .wait });
}

fn atQuestions(reader: *const Reader) bool {
    return !reader.head and reader.atWord("match", &.{.@"{"});
}

pub fn primary(reader: *Reader) Error!*const Expr {
    const token = reader.now();
    const from = token.span.from;
    switch (token.tag) {
        .number => {
            _ = reader.take();
            return node(reader, from, try number(reader, token));
        },
        .text, .long_text => {
            _ = reader.take();
            return node(reader, from, .{ .text = try texts.pieces(reader, token) });
        },
        .letter => {
            _ = reader.take();
            return node(reader, from, .{ .letter = try texts.letter(reader, token) });
        },
        .true, .false => {
            _ = reader.take();
            return node(reader, from, .{ .boolean = token.tag == .true });
        },
        .null => {
            _ = reader.take();
            return node(reader, from, .null);
        },
        .self => {
            _ = reader.take();
            return node(reader, from, .self);
        },
        .@"." => {
            _ = reader.take();
            const name = try reader.anyName();
            return node(reader, from, .{ .case = name.text });
        },
        .@"(" => {
            _ = reader.take();
            const values = try reader.list(tree.Argument, .@")", argument);
            if (values.len == 0) return reader.refuse(from, "nothing between ( )");
            return node(reader, from, .{ .tuple = .{ .values = values, .unit = try unit(reader) } });
        },
        .@"[" => return listOrMap(reader),
        .name => {
            if (atMatch(reader)) return match(reader);
            const name = try reader.name();
            return node(reader, from, .{ .name = .{ .text = name.text, .types = try givenTypes(reader, name) } });
        },
        else => return reader.fail("wanted a value"),
    }
}

/// The unit that touches the end of a bracket: `(1, 2)m/s`.
fn unit(reader: *Reader) Error![]const u8 {
    if (!reader.at(.name) or !reader.touches()) return "";
    const from = reader.take().span.from;
    while (reader.touches() and reader.atAny(&.{ .@"/", .@"*" }) and reader.next().tag == .name and reader.next().span.from == reader.now().span.to) {
        _ = reader.take();
        _ = reader.take();
    }
    return reader.source.cut(reader.since(from));
}

fn number(reader: *Reader, token: Token) Error!Expr.Is {
    const text = reader.textOf(token);
    var plain: std.ArrayList(u8) = .empty;
    const base: u8 = if (std.mem.startsWith(u8, text, "0x")) 16 else if (std.mem.startsWith(u8, text, "0b")) 2 else 10;
    var i: usize = if (base == 10) 0 else 2;
    var whole = true;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c == '_') continue;
        const exponent = base == 10 and c == 'e' and i + 1 < text.len and (std.ascii.isDigit(text[i + 1]) or text[i + 1] == '-' or text[i + 1] == '+');
        if (c == '.' or exponent) {
            whole = false;
            try plain.append(reader.arena, c);
            if (exponent) {
                i += 1;
                try plain.append(reader.arena, text[i]);
            }
        } else if (if (base == 16) std.ascii.isHex(c) else std.ascii.isDigit(c)) try plain.append(reader.arena, c) else break;
    }
    const of = text[i..];
    if (whole) return .{ .whole = .{ .unit = of, .value = std.fmt.parseInt(u64, plain.items, base) catch |e|
        return reader.mistakes.fail(reader.source, token.span, "{s}", .{if (e == error.Overflow) "this number is too big" else "this is not a number"}) } };
    return .{ .decimal = .{ .unit = of, .value = std.fmt.parseFloat(f64, plain.items) catch return reader.refuse(token.span.from, "this is not a number") } };
}

fn listOrMap(reader: *Reader) Error!*const Expr {
    const from = reader.take().span.from;
    if (reader.eat(.@":")) {
        try reader.need(.@"]");
        return node(reader, from, .{ .map = &.{} });
    }
    const Entry = struct { key: *const Expr, value: ?*const Expr };
    const entries = try reader.list(Entry, .@"]", struct {
        fn entry(p: *Reader) Error!Entry {
            const key = try expression(p);
            return .{ .key = key, .value = if (p.eat(.@":")) try expression(p) else null };
        }
    }.entry);
    if (entries.len > 0 and entries[0].value != null) {
        const pairs = try reader.arena.alloc([2]*const Expr, entries.len);
        for (entries, pairs) |e, *to| to.* = .{ e.key, e.value orelse return reader.mistakes.fail(reader.source, e.key.span, "wanted a value for this as well", .{}) };
        return node(reader, from, .{ .map = pairs });
    }
    const list = try reader.arena.alloc(*const Expr, entries.len);
    for (entries, list) |e, *to| {
        if (e.value) |v| return reader.mistakes.fail(reader.source, v.span, "only this one has a value", .{});
        to.* = e.key;
    }
    return node(reader, from, .{ .list = list });
}

fn match(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const questions = atQuestions(reader);
    _ = reader.take();
    const of = if (questions) null else try head(reader);
    const arms = try reader.block(tree.Match.Arm, if (questions) question else arm);
    if (arms.len == 0) return reader.refuse(from, "this match has no answers");
    return node(reader, from, .{ .match = .{ .of = of, .arms = arms } });
}

fn question(reader: *Reader) Error!tree.Match.Arm {
    const from = reader.now().span.from;
    const asked = if (reader.eat(.@"else")) null else try rest(reader, try level(reader, 0));
    const body = try answer(reader);
    return .{ .span = reader.since(from), .is = if (asked) |a| .{ .question = a } else .otherwise, .body = body };
}

fn arm(reader: *Reader) Error!tree.Match.Arm {
    const from = reader.now().span.from;
    if (reader.eat(.@"else")) {
        const body = try answer(reader);
        return .{ .span = reader.since(from), .is = .otherwise, .body = body };
    }
    var cases: std.ArrayList(tree.Match.Pattern) = .empty;
    while (true) {
        try cases.append(reader.arena, try pattern(reader));
        if (!reader.eat(.@",")) break;
    }
    const body = try answer(reader);
    return .{ .span = reader.since(from), .is = .{ .cases = cases.items }, .body = body };
}

fn pattern(reader: *Reader) Error!tree.Match.Pattern {
    if (reader.at(.@".")) return reader.fail("a case is written without a dot here");
    if (reader.at(.name)) return .{ .case = .{ .name = try reader.name(), .carries = if (reader.eat(.@"(")) try reader.list(tree.Name, .@")", Reader.name) else &.{} } };
    if (!reader.atAny(&.{ .number, .text, .letter, .@"-", .true, .false, .null })) return reader.fail("wanted a case or a value");
    const first = try single(reader);
    const o = operator(reader) orelse return .{ .value = first };
    if (o != .@"..<" and o != .@"..=") return .{ .value = first };
    _ = reader.take();
    return .{ .range = .{ .from = first, .operator = o, .to = try single(reader) } };
}

fn answer(reader: *Reader) Error!tree.Body {
    try reader.need(.@"=>");
    if (reader.at(.@"{")) return .{ .block = try code.body(reader) };
    return .{ .value = if (code.atLeave(reader)) try leaving(reader) else try expression(reader) };
}
