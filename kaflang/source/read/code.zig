//! Reads statements.
const std = @import("std");
const tree = @import("../tree.zig");
const members = @import("members.zig");
const types = @import("types.zig");
const matches = @import("matches.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Expr = tree.Expr;
const Statement = tree.Statement;

pub fn body(reader: *Reader) Error![]const Statement {
    return reader.block(Statement, statement);
}

/// What stands behind `=>`: `{ ... }`, a value, or one change such as `count += 1`.
pub fn shortBody(reader: *Reader) Error!tree.Body {
    if (reader.at(.@"{")) return .{ .block = try body(reader) };
    const from = reader.now().span.from;
    const first = try expressions.expression(reader);
    const is = try change(reader, &.{first}) orelse return .{ .value = first };
    return .{ .block = try reader.arena.dupe(Statement, &.{.{ .span = reader.since(from), .is = is }}) };
}

pub fn statement(reader: *Reader) Error!Statement {
    const depth = reader.depth;
    defer reader.depth = depth;
    try reader.goDeeper();

    const from = reader.now().span.from;
    const is = try withoutSpan(reader);
    return .{ .span = reader.since(from), .is = is };
}

fn withoutSpan(reader: *Reader) Error!Statement.Is {
    switch (reader.now().tag) {
        .let, .@"var" => return .{ .variable = try variable(reader) },
        .@"if" => return .{ .choice = try choice(reader) },
        .@"for" => return .{ .loop = try loop(reader) },
        .@"while" => {
            _ = reader.take();
            return .{ .repeat = .{ .condition = try condition(reader), .body = try body(reader) } };
        },
        .@"return", .@"break", .@"continue", .fail => return .{ .leave = try leave(reader) },
        .@"defer" => {
            _ = reader.take();
            const later = try call(reader);
            return .{ .later = if (reader.follows(.@"catch")) try expressions.rest(reader, later) else later };
        },
        .@"fn" => return .{ .function = try members.function(reader, false, .must) },
        .name => {
            // `send(page)` calls a function of that name.
            const has_bracket = reader.atWord("send", &.{.@"("}) and !reader.nextTouches();
            if (has_bracket or reader.atWord("send", &.{ .name, .self })) {
                _ = reader.takeAs(.word);
                return .{ .send = try call(reader) };
            }
            if (reader.atWord("on", &.{.name})) return .{ .handler = try members.handler(reader) };
            if (matches.atMatch(reader)) return .{ .do = try expressions.expression(reader) };
        },
        else => {},
    }
    return changeOrCall(reader);
}

fn saysNothing(reader: *Reader, from: u32, first: *const Expr) Error {
    try reader.lookForHabits();
    const has_signs_twice = reader.sameLine() and reader.now().tag == reader.next().tag and reader.nextTouches();
    if (has_signs_twice and reader.at(.@"+")) return reader.refuse(from, "write += 1");
    if (has_signs_twice and reader.at(.@"-")) return reader.refuse(from, "write -= 1");
    const has_type_before = first.is == .name and reader.sameLine() and reader.at(.name);
    if (has_type_before) return reader.refuse(from, "a type stands behind the name, as in let size: int = 3, or only size: int in a struct");
    return reader.refuse(from, "this line does nothing");
}

fn changeOrCall(reader: *Reader) Error!Statement.Is {
    const from = reader.now().span.from;
    const first = try expressions.single(reader);
    var to: std.ArrayList(*const Expr) = .empty;
    try to.append(reader.arena, first);
    while (reader.eat(.@",")) try to.append(reader.arena, try expressions.single(reader));

    if (try change(reader, to.items)) |found| return found;

    const stands_alone = to.items.len == 1;
    if (stands_alone and reader.follows(.@"{")) {
        if (try callWithContents(reader, from, first)) |found| return .{ .do = found };
    }

    const does_something = stands_alone and switch (first.is) {
        .call, .@"try", .wait => true,
        else => false,
    };
    const may_go_on = first.is == .minus or first.is == .lend;
    if (!does_something and may_go_on) return reader.refuse(from, "this line does nothing. If it goes on with the one before, put this sign at the end of that");
    if (!does_something) return saysNothing(reader, from, first);
    return .{ .do = if (reader.follows(.@"catch")) try expressions.rest(reader, first) else first };
}

/// Nothing when no sign such as `+=` follows.
fn change(reader: *Reader, to: []const *const Expr) Error!?Statement.Is {
    if (!reader.sameLine()) return null;
    const sign = changes.get(@tagName(reader.now().tag)) orelse return null;
    _ = reader.take();
    return .{ .change = .{ .to = try reader.arena.dupe(*const Expr, to), .with = sign.with, .value = try valueFor(reader, to.len) } };
}

const ChangeSign = struct { with: ?tree.Operator };
const changes = std.StaticStringMap(ChangeSign).initComptime(.{
    .{ "=", ChangeSign{ .with = null } },
    .{ "+=", ChangeSign{ .with = .@"+" } },
    .{ "-=", ChangeSign{ .with = .@"-" } },
    .{ "*=", ChangeSign{ .with = .@"*" } },
    .{ "/=", ChangeSign{ .with = .@"/" } },
    .{ "%=", ChangeSign{ .with = .@"%" } },
    .{ "&=", ChangeSign{ .with = .@"&" } },
    .{ "|=", ChangeSign{ .with = .@"|" } },
    .{ "^=", ChangeSign{ .with = .@"^" } },
});

/// A call that stands alone may have contents: `form { ... }`, also after `try` and `wait`. Gives nothing when `first` cannot be called.
fn callWithContents(reader: *Reader, from: u32, first: *const Expr) Error!?*const Expr {
    const of, const values = switch (first.is) {
        inline .@"try", .wait => |inside, mark| {
            const whole = try callWithContents(reader, inside.span.from, inside) orelse return null;
            return try expressions.node(reader, from, @unionInit(Expr.Is, @tagName(mark), whole));
        },
        .call => |called| .{ called.of, called.values },
        .name, .member => .{ first, &.{} },
        else => return null,
    };
    const contents = try body(reader);
    return try expressions.node(reader, from, .{ .call = .{ .of = of, .values = values, .contents = contents } });
}

/// What `defer` and `send` are followed by.
fn call(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const found = try expressions.single(reader);
    if (found.is != .call) return reader.refuse(from, "wanted a call");
    return found;
}

fn variable(reader: *Reader) Error!tree.Variable {
    const may_change = reader.take().tag == .@"var";
    const names = try commaNames(reader);
    const its_type = if (reader.eat(.@":")) try types.full(reader) else null;
    if (!reader.eat(.@"=")) return reader.fail("wanted = and a value");
    return .{ .names = names, .changes = may_change, .type = its_type, .value = try valueFor(reader, names.len) };
}

/// Several places take several values: `a, b = b, a`.
fn valueFor(reader: *Reader, places: usize) Error!*const Expr {
    return if (places > 1) sideBySide(reader) else expressions.expression(reader);
}

fn commaNames(reader: *Reader) Error![]const tree.Name {
    if (reader.at(.@"(")) return reader.refuse(reader.now().span.from, "names stand side by side without brackets, as in let x, y = place");
    if (reader.at(.@".")) return reader.refuse(reader.now().span.from, "match looks into a case: match shape { }, with circle(size) => ... on a line of its own inside");
    var names: std.ArrayList(tree.Name) = .empty;
    while (true) {
        try names.append(reader.arena, try reader.smallName());
        if (!reader.eat(.@",")) return names.items;
    }
}

fn choice(reader: *Reader) Error!tree.If {
    _ = reader.take();
    return .{
        .condition = try condition(reader),
        .then = try body(reader),
        .otherwise = if (reader.eat(.@"else")) try otherwise(reader) else &.{},
    };
}

fn otherwise(reader: *Reader) Error![]const Statement {
    if (!reader.at(.@"if")) return body(reader);
    return reader.arena.dupe(Statement, &.{try statement(reader)});
}

fn condition(reader: *Reader) Error!tree.Condition {
    if (!reader.eat(.let)) return .{ .value = try expressions.head(reader) };
    const lent = reader.eat(.@"&");
    const names = try commaNames(reader);
    try reader.need(.@"=");
    return .{ .names = names, .lent = lent, .value = try expressions.head(reader) };
}

fn loop(reader: *Reader) Error!tree.For {
    _ = reader.take();
    const lent = reader.eat(.@"&");
    const names = try commaNames(reader);
    try reader.need(.in);
    return .{ .lent = lent, .names = names, .of = try expressions.head(reader), .body = try body(reader) };
}

pub fn atLeave(reader: *const Reader) bool {
    return reader.atAny(&.{ .@"return", .@"break", .@"continue", .fail });
}

pub fn leave(reader: *Reader) Error!tree.Leave {
    const word = reader.take();
    const may_have_value = word.tag == .@"return" or word.tag == .fail;
    const at_end = reader.now().first or reader.atAny(&.{ .@"}", .@")", .@",", .end });
    const value = if (may_have_value and !at_end) try sideBySide(reader) else null;

    return switch (word.tag) {
        .@"return" => .{ .how = .@"return", .value = value },
        .@"break" => .{ .how = .@"break", .value = null },
        .@"continue" => .{ .how = .@"continue", .value = null },
        else => .{ .how = .fail, .value = value orelse return reader.fail("say what went wrong") },
    };
}

/// `return at, true` gives back two values, as a tuple.
fn sideBySide(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const first = try expressions.expression(reader);
    const has_more = reader.open_brackets == 0 and reader.at(.@",");
    if (!has_more) return first;

    var values: std.ArrayList(tree.Argument) = .empty;
    try values.append(reader.arena, .{ .name = null, .value = first });
    while (reader.eat(.@",")) try values.append(reader.arena, .{ .name = null, .value = try expressions.expression(reader) });
    return expressions.node(reader, from, .{ .tuple = .{ .values = values.items, .unit = "" } });
}
