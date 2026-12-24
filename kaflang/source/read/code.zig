//! Reads statements.
const std = @import("std");
const tree = @import("../tree.zig");
const items = @import("items.zig");
const types = @import("types.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Expr = tree.Expr;
const Statement = tree.Statement;

pub fn body(reader: *Reader) Error![]const Statement {
    return reader.block(Statement, statement);
}

pub fn statement(reader: *Reader) Error!Statement {
    const from = reader.now().span.from;
    const is = try one(reader);
    return .{ .span = reader.since(from), .is = is };
}

const Is = @FieldType(Statement, "is");

fn one(reader: *Reader) Error!Is {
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
            return .{ .later = try call(reader) };
        },
        .@"fn" => return .{ .function = try items.function(reader, false, .must) },
        .name => {
            if (reader.atWord("send", &.{ .name, .self })) {
                _ = reader.take();
                return .{ .send = try call(reader) };
            }
            if (reader.atWord("on", &.{.name})) return .{ .handler = try items.handler(reader) };
            if (expressions.atMatch(reader)) return .{ .do = try expressions.expression(reader) };
        },
        else => {},
    }
    return changeOrCall(reader);
}

fn changeOrCall(reader: *Reader) Error!Is {
    const from = reader.now().span.from;
    const first = try expressions.single(reader);
    var to: std.ArrayList(*const Expr) = .empty;
    try to.append(reader.arena, first);
    while (reader.eat(.@",")) try to.append(reader.arena, try expressions.single(reader));

    if (reader.sameLine()) if (changes.get(@tagName(reader.now().tag))) |how| {
        _ = reader.take();
        return .{ .change = .{ .to = to.items, .with = how.with, .value = try expressions.expression(reader) } };
    };
    // A call that stands alone may have contents: `form { ... }`.
    if (to.items.len == 1 and reader.follows(.@"{")) switch (first.is) {
        .call => |c| return .{ .do = try reader.keep(Expr{
            .is = .{ .call = .{ .of = c.of, .values = c.values, .contents = try body(reader) } },
            .span = reader.since(from),
        }) },
        .name => return .{ .do = try reader.keep(Expr{
            .is = .{ .call = .{ .of = first, .values = &.{}, .contents = try body(reader) } },
            .span = reader.since(from),
        }) },
        else => {},
    };
    const does = to.items.len == 1 and switch (first.is) {
        .call, .@"try", .wait => true,
        else => false,
    };
    if (!does) return reader.refuse(from, "this line does nothing");
    return .{ .do = if (reader.follows(.@"catch")) try expressions.rest(reader, first) else first };
}

const How = struct { with: ?tree.Operator };
const changes = std.StaticStringMap(How).initComptime(.{
    .{ "=", How{ .with = null } },
    .{ "+=", How{ .with = .@"+" } },
    .{ "-=", How{ .with = .@"-" } },
    .{ "*=", How{ .with = .@"*" } },
    .{ "/=", How{ .with = .@"/" } },
    .{ "%=", How{ .with = .@"%" } },
    .{ "&=", How{ .with = .@"&" } },
    .{ "|=", How{ .with = .@"|" } },
    .{ "^=", How{ .with = .@"^" } },
});

/// What `defer` and `send` are followed by.
fn call(reader: *Reader) Error!*const Expr {
    const from = reader.now().span.from;
    const e = try expressions.single(reader);
    if (e.is != .call) return reader.refuse(from, "wanted a call");
    return e;
}

fn variable(reader: *Reader) Error!tree.Variable {
    const changes_later = reader.take().tag == .@"var";
    const names = try commaNames(reader);
    const t = if (reader.eat(.@":")) try types.full(reader) else null;
    if (!reader.at(.@"=")) return reader.fail("wanted = and a value");
    _ = reader.take();
    return .{ .names = names, .changes = changes_later, .type = t, .value = try expressions.expression(reader) };
}

fn commaNames(reader: *Reader) Error![]const tree.Name {
    var out: std.ArrayList(tree.Name) = .empty;
    while (true) {
        try out.append(reader.arena, try reader.smallName());
        if (!reader.eat(.@",")) return out.items;
    }
}

fn choice(reader: *Reader) Error!tree.If {
    _ = reader.take();
    const c = try condition(reader);
    const then = try body(reader);
    if (!reader.eat(.@"else")) return .{ .condition = c, .then = then, .otherwise = &.{} };
    if (!reader.at(.@"if")) return .{ .condition = c, .then = then, .otherwise = try body(reader) };
    const more = try reader.arena.alloc(Statement, 1);
    more[0] = try statement(reader);
    return .{ .condition = c, .then = then, .otherwise = more };
}

fn condition(reader: *Reader) Error!tree.Condition {
    if (!reader.eat(.let)) return .{ .name = null, .value = try expressions.head(reader) };
    const name = try reader.smallName();
    try reader.need(.@"=");
    return .{ .name = name, .value = try expressions.head(reader) };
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
    var out: tree.Leave = .{ .value = null, .how = switch (word.tag) {
        .@"return" => .@"return",
        .@"break" => .@"break",
        .@"continue" => .@"continue",
        else => .fail,
    } };
    const has_value = (out.how == .@"return" or out.how == .fail) and !reader.now().first and !reader.atAny(&.{ .@"}", .@")", .@",", .end });
    if (!has_value) {
        if (out.how == .fail) return reader.fail("say what went wrong");
        return out;
    }
    const from = reader.now().span.from;
    const first = try expressions.expression(reader);
    out.value = first;
    if (reader.deep > 0 or !reader.at(.@",")) return out;
    // `return at, true` gives back two values.
    var values: std.ArrayList(tree.Argument) = .empty;
    try values.append(reader.arena, .{ .name = null, .value = first });
    while (reader.eat(.@",")) try values.append(reader.arena, .{ .name = null, .value = try expressions.expression(reader) });
    out.value = try reader.keep(Expr{ .is = .{ .tuple = .{ .values = values.items, .unit = "" } }, .span = reader.since(from) });
    return out;
}
