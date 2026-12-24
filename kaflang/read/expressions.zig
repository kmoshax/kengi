//! Reads values and everything that is worked out.
const std = @import("std");
const tree = @import("../tree.zig");
const reader = @import("reader.zig");
const code = @import("code.zig");
const types = @import("types.zig");
const texts = @import("texts.zig");
const Reader = reader.Reader;
const Error = reader.Error;
const Expr = tree.Expr;
const Operator = tree.Operator;

/// Anything that has a value.
pub fn expression(r: *Reader) Error!*const Expr {
    const from = r.now().span.from;
    if (try function(r)) |f| return f;
    const e = try rest(r, try level(r, 0));
    if (!r.follows(.@"?")) return e;
    _ = r.take();
    const yes = try expression(r);
    try r.need(.@":");
    return node(r, from, .{ .choice = .{ .condition = e, .yes = yes, .no = try expression(r) } });
}

/// Between `if` and `{`, where a `{` is never part of the value.
pub fn head(r: *Reader) Error!*const Expr {
    const was = r.head;
    r.head = true;
    defer r.head = was;
    return expression(r);
}

pub fn argument(r: *Reader) Error!tree.Argument {
    const named = (r.at(.name) or r.now().tag.isWord()) and r.next().tag == .@":";
    const name = if (named) try r.anyName() else null;
    if (named) try r.need(.@":");
    return .{ .name = name, .value = try expression(r) };
}

fn node(r: *Reader, from: u32, is: Expr.Is) Error!*const Expr {
    return r.keep(Expr{ .span = r.since(from), .is = is });
}

/// `x => x + 1`, `(a, b) => { ... }`
fn function(r: *Reader) Error!?*const Expr {
    const from = r.now().span.from;
    const names: []const tree.Name = if (r.at(.name) and r.next().tag == .@"=>")
        try r.arena.dupe(tree.Name, &.{try r.name()})
    else if (r.at(.@"(") and isFunction(r)) blk: {
        _ = r.take();
        break :blk try r.list(tree.Name, .@")", Reader.name);
    } else return null;
    try r.need(.@"=>");
    const body: tree.Body = if (r.at(.@"{")) .{ .block = try code.body(r) } else .{ .value = try expression(r) };
    return try node(r, from, .{ .function = .{ .receives = names, .body = body } });
}
fn isFunction(r: *const Reader) bool {
    var i = r.i + 1;
    while (r.tokens[i].tag == .name or r.tokens[i].tag == .@",") i += 1;
    return r.tokens[i].tag == .@")" and r.tokens[i + 1].tag == .@"=>";
}

/// `a ?? b`, `a ?? { ... }`, `a catch b` and `a catch error { ... }`, any number of them.
pub fn rest(r: *Reader, first: *const Expr) Error!*const Expr {
    var e = first;
    while (r.follows(.@"??") or r.follows(.@"catch")) {
        const missing = r.take().tag == .@"??";
        const mistake = if (!missing and r.at(.name) and r.next().tag == .@"{") try r.name() else null;
        const then: tree.Body = if (r.at(.@"{"))
            .{ .block = try code.body(r) }
        else if (code.atLeave(r))
            .{ .value = try leaving(r) }
        else
            .{ .value = try level(r, 0) };
        e = try node(r, first.span.from, if (missing)
            .{ .missing = .{ .of = e, .then = then } }
        else
            .{ .failed = .{ .of = e, .mistake = mistake, .then = then } });
    }
    return e;
}

fn leaving(r: *Reader) Error!*const Expr {
    const from = r.now().span.from;
    const l = try code.leave(r);
    return node(r, from, .{ .leave = l });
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

fn level(r: *Reader, n: usize) Error!*const Expr {
    if (n == levels.len) return single(r);
    const from = r.now().span.from;
    var a = try level(r, n + 1);
    var times: usize = 0;
    while (operator(r)) |o| {
        if (std.mem.indexOfScalar(Operator, levels[n], o) == null) break;
        times += 1;
        if (times > 1 and n == comparing) return r.fail("two comparisons in a row. Join them with &&");
        if (times > 1 and n == ranging) return r.fail("a range has one beginning and one end");
        _ = r.take();
        if (o == .@">>") _ = r.take();
        const b = try level(r, n + 1);
        a = try node(r, from, .{ .two = .{ .operator = o, .a = a, .b = b } });
    }
    if (r.follows(.@"..")) return r.fail("say ..< to stop before the end, or ..= to reach it");
    return a;
}
/// The sign between two values, if one stands here.
fn operator(r: *const Reader) ?Operator {
    if (!r.sameLine()) return null;
    // `>>` is not a sign of its own, because of `[string: Ring<Ring<int>>]`.
    if (r.at(.@">") and r.next().tag == .@">" and r.next().span.from == r.now().span.to) return .@">>";
    return std.meta.stringToEnum(Operator, @tagName(r.now().tag));
}

/// A value with everything that hangs on it: `!list[3].isEmpty`.
pub fn single(r: *Reader) Error!*const Expr {
    const from = r.now().span.from;
    switch (r.now().tag) {
        inline .@"!", .@"-", .@"~", .@"&", .@"try", .wait => |tag| {
            _ = r.take();
            const e = try single(r);
            const name = switch (tag) {
                .@"!" => "not",
                .@"-" => "minus",
                .@"~" => "flip",
                .@"&" => "lend",
                else => @tagName(tag),
            };
            return node(r, from, @unionInit(Expr.Is, name, e));
        },
        else => {},
    }
    var e = try primary(r);
    while (true) {
        if (r.at(.@".") or r.at(.@"?.")) {
            const maybe = r.take().tag == .@"?.";
            const name = try r.anyName();
            e = try node(r, from, .{ .member = .{ .of = e, .name = name, .types = try givenTypes(r, name), .maybe = maybe } });
        } else if (r.follows(.@"(")) {
            _ = r.take();
            const values = try r.list(tree.Argument, .@")", argument);
            e = try node(r, from, .{ .call = .{ .of = e, .values = values, .contents = null } });
        } else if (r.follows(.@"[")) {
            _ = r.take();
            const values = try r.list(tree.Argument, .@"]", argument);
            e = try node(r, from, .{ .index = .{ .of = e, .values = values } });
        } else if (r.follows(.as)) {
            _ = r.take();
            if (!r.eat(.@"?")) return r.fail("wanted as?, because it may be something else");
            e = try node(r, from, .{ .as = .{ .of = e, .type = try types.plain(r) } });
        } else return e;
    }
}

/// Types have capital letters and values do not, so `Ring<u8, 64>()` is never a comparison.
fn givenTypes(r: *Reader, name: tree.Name) Error![]const tree.Type.Of {
    return if (reader.isBig(name.text) and r.at(.@"<") and r.touches()) types.given(r) else &.{};
}

/// `match` is a word only where something to match follows it.
pub fn atMatch(r: *const Reader) bool {
    return atQuestions(r) or r.atWord("match", &.{ .name, .number, .text, .letter, .self, .@"try", .wait });
}
fn atQuestions(r: *const Reader) bool {
    return !r.head and r.atWord("match", &.{.@"{"});
}

pub fn primary(r: *Reader) Error!*const Expr {
    const token = r.now();
    const from = token.span.from;
    switch (token.tag) {
        .number => {
            _ = r.take();
            return node(r, from, try number(r, token));
        },
        .text, .long_text => {
            _ = r.take();
            return node(r, from, .{ .text = try texts.pieces(r, token) });
        },
        .letter => {
            _ = r.take();
            return node(r, from, .{ .letter = try texts.letter(r, token) });
        },
        .color => {
            _ = r.take();
            const text = r.textOf(token)[1..];
            var parts: [4]u8 = .{ 0, 0, 0, 255 };
            for (parts[0 .. text.len / 2], 0..) |*p, i| p.* = std.fmt.parseInt(u8, text[i * 2 ..][0..2], 16) catch unreachable;
            return node(r, from, .{ .color = parts });
        },
        .true, .false => {
            _ = r.take();
            return node(r, from, .{ .boolean = token.tag == .true });
        },
        .null => {
            _ = r.take();
            return node(r, from, .null);
        },
        .self => {
            _ = r.take();
            return node(r, from, .self);
        },
        .@"." => {
            _ = r.take();
            const name = try r.anyName();
            return node(r, from, .{ .case = name.text });
        },
        .@"(" => {
            _ = r.take();
            const values = try r.list(tree.Argument, .@")", argument);
            if (values.len == 0) return r.refuse(from, "nothing between ( )");
            return node(r, from, .{ .tuple = .{ .values = values, .unit = try unit(r) } });
        },
        .@"[" => return listOrMap(r),
        .name => {
            if (atMatch(r)) return match(r);
            const name = try r.name();
            return node(r, from, .{ .name = .{ .text = name.text, .types = try givenTypes(r, name) } });
        },
        else => return r.fail("wanted a value"),
    }
}

/// The unit that touches the end of a bracket: `(1, 2)m/s`.
fn unit(r: *Reader) Error![]const u8 {
    if (!r.at(.name) or !r.touches()) return "";
    const from = r.take().span.from;
    while (r.touches() and r.atAny(&.{ .@"/", .@"*" }) and r.next().tag == .name and r.next().span.from == r.now().span.to) {
        _ = r.take();
        _ = r.take();
    }
    return r.source.cut(r.since(from));
}

fn number(r: *Reader, token: reader.Token) Error!Expr.Is {
    const text = r.textOf(token);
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
            try plain.append(r.arena, c);
            if (exponent) {
                i += 1;
                try plain.append(r.arena, text[i]);
            }
        } else if (if (base == 16) std.ascii.isHex(c) else std.ascii.isDigit(c)) try plain.append(r.arena, c) else break;
    }
    const of = text[i..];
    if (whole) return .{ .whole = .{ .unit = of, .value = std.fmt.parseInt(u64, plain.items, base) catch |e|
        return r.mistakes.fail(r.source, token.span, "{s}", .{if (e == error.Overflow) "this number is too big" else "this is not a number"}) } };
    return .{ .decimal = .{ .unit = of, .value = std.fmt.parseFloat(f64, plain.items) catch return r.refuse(token.span.from, "this is not a number") } };
}

fn listOrMap(r: *Reader) Error!*const Expr {
    const from = r.take().span.from;
    if (r.eat(.@":")) {
        try r.need(.@"]");
        return node(r, from, .{ .map = &.{} });
    }
    const Entry = struct { key: *const Expr, value: ?*const Expr };
    const entries = try r.list(Entry, .@"]", struct {
        fn entry(p: *Reader) Error!Entry {
            const key = try expression(p);
            return .{ .key = key, .value = if (p.eat(.@":")) try expression(p) else null };
        }
    }.entry);
    if (entries.len > 0 and entries[0].value != null) {
        const pairs = try r.arena.alloc([2]*const Expr, entries.len);
        for (entries, pairs) |e, *to| to.* = .{ e.key, e.value orelse return r.mistakes.fail(r.source, e.key.span, "wanted a value for this as well", .{}) };
        return node(r, from, .{ .map = pairs });
    }
    const list = try r.arena.alloc(*const Expr, entries.len);
    for (entries, list) |e, *to| {
        if (e.value) |v| return r.mistakes.fail(r.source, v.span, "only this one has a value", .{});
        to.* = e.key;
    }
    return node(r, from, .{ .list = list });
}

fn match(r: *Reader) Error!*const Expr {
    const from = r.now().span.from;
    const questions = atQuestions(r);
    _ = r.take();
    const of = if (questions) null else try head(r);
    const arms = try r.block(tree.Match.Arm, if (questions) question else arm);
    if (arms.len == 0) return r.refuse(from, "this match has no answers");
    return node(r, from, .{ .match = .{ .of = of, .arms = arms } });
}
fn question(r: *Reader) Error!tree.Match.Arm {
    const from = r.now().span.from;
    const asked = if (r.eat(.@"else")) null else try rest(r, try level(r, 0));
    const body = try answer(r);
    return .{ .span = r.since(from), .is = if (asked) |a| .{ .question = a } else .otherwise, .body = body };
}
fn arm(r: *Reader) Error!tree.Match.Arm {
    const from = r.now().span.from;
    if (r.eat(.@"else")) {
        const body = try answer(r);
        return .{ .span = r.since(from), .is = .otherwise, .body = body };
    }
    var cases: std.ArrayList(tree.Match.Pattern) = .empty;
    while (true) {
        try cases.append(r.arena, try pattern(r));
        if (!r.eat(.@",")) break;
    }
    const body = try answer(r);
    return .{ .span = r.since(from), .is = .{ .cases = cases.items }, .body = body };
}
fn pattern(r: *Reader) Error!tree.Match.Pattern {
    if (r.at(.@".")) return r.fail("a case is written without a dot here");
    if (r.at(.name)) return .{ .case = .{ .name = try r.name(), .carries = if (r.eat(.@"(")) try r.list(tree.Name, .@")", Reader.name) else &.{} } };
    if (!r.atAny(&.{ .number, .text, .letter, .@"-", .true, .false, .null })) return r.fail("wanted a case or a value");
    const first = try single(r);
    const o = operator(r) orelse return .{ .value = first };
    if (o != .@"..<" and o != .@"..=") return .{ .value = first };
    _ = r.take();
    return .{ .range = .{ .from = first, .operator = o, .to = try single(r) } };
}
fn answer(r: *Reader) Error!tree.Body {
    try r.need(.@"=>");
    if (r.at(.@"{")) return .{ .block = try code.body(r) };
    return .{ .value = if (code.atLeave(r)) try leaving(r) else try expression(r) };
}
