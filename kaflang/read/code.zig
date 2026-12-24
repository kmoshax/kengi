//! Reads statements.
const std = @import("std");
const tree = @import("../tree.zig");
const reader = @import("reader.zig");
const items = @import("items.zig");
const types = @import("types.zig");
const expressions = @import("expressions.zig");
const Reader = reader.Reader;
const Error = reader.Error;
const Expr = tree.Expr;
const Statement = tree.Statement;

pub fn body(r: *Reader) Error![]const Statement {
    return r.block(Statement, statement);
}

pub fn statement(r: *Reader) Error!Statement {
    const from = r.now().span.from;
    const is = try one(r);
    return .{ .span = r.since(from), .is = is };
}

const Is = @FieldType(Statement, "is");
fn one(r: *Reader) Error!Is {
    switch (r.now().tag) {
        .let, .@"var" => return .{ .variable = try variable(r) },
        .@"if" => return .{ .choice = try choice(r) },
        .@"for" => return .{ .loop = try loop(r) },
        .@"while" => {
            _ = r.take();
            return .{ .repeat = .{ .condition = try condition(r), .body = try body(r) } };
        },
        .@"return", .@"break", .@"continue", .fail => return .{ .leave = try leave(r) },
        .@"defer" => {
            _ = r.take();
            return .{ .later = try call(r) };
        },
        .@"fn" => return .{ .function = try items.function(r, false, .must) },
        .name => {
            if (r.atWord("send", &.{ .name, .self })) {
                _ = r.take();
                return .{ .send = try call(r) };
            }
            if (r.atWord("on", &.{.name})) return .{ .handler = try items.handler(r) };
            if (expressions.atMatch(r)) return .{ .do = try expressions.expression(r) };
        },
        else => {},
    }
    return changeOrCall(r);
}

fn changeOrCall(r: *Reader) Error!Is {
    const from = r.now().span.from;
    const first = try expressions.single(r);
    var to: std.ArrayList(*const Expr) = .empty;
    try to.append(r.arena, first);
    while (r.eat(.@",")) try to.append(r.arena, try expressions.single(r));

    if (r.sameLine()) if (changes.get(@tagName(r.now().tag))) |how| {
        _ = r.take();
        return .{ .change = .{ .to = to.items, .with = how.with, .value = try expressions.expression(r) } };
    };
    // A call that stands alone may have contents: `form { ... }`.
    if (to.items.len == 1 and r.follows(.@"{")) switch (first.is) {
        .call => |c| return .{ .do = try r.keep(Expr{
            .is = .{ .call = .{ .of = c.of, .values = c.values, .contents = try body(r) } },
            .span = r.since(from),
        }) },
        .name => return .{ .do = try r.keep(Expr{
            .is = .{ .call = .{ .of = first, .values = &.{}, .contents = try body(r) } },
            .span = r.since(from),
        }) },
        else => {},
    };
    const does = to.items.len == 1 and switch (first.is) {
        .call, .@"try", .wait => true,
        else => false,
    };
    if (!does) return r.refuse(from, "this line does nothing");
    return .{ .do = if (r.follows(.@"catch")) try expressions.rest(r, first) else first };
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
fn call(r: *Reader) Error!*const Expr {
    const from = r.now().span.from;
    const e = try expressions.single(r);
    if (e.is != .call) return r.refuse(from, "wanted a call");
    return e;
}

fn variable(r: *Reader) Error!tree.Variable {
    const changes_later = r.take().tag == .@"var";
    const names = try commaNames(r);
    const t = if (r.eat(.@":")) try types.full(r) else null;
    if (!r.at(.@"=")) return r.fail("wanted = and a value");
    _ = r.take();
    return .{ .names = names, .changes = changes_later, .type = t, .value = try expressions.expression(r) };
}
fn commaNames(r: *Reader) Error![]const tree.Name {
    var out: std.ArrayList(tree.Name) = .empty;
    while (true) {
        try out.append(r.arena, try r.smallName());
        if (!r.eat(.@",")) return out.items;
    }
}

fn choice(r: *Reader) Error!tree.If {
    _ = r.take();
    const c = try condition(r);
    const then = try body(r);
    if (!r.eat(.@"else")) return .{ .condition = c, .then = then, .otherwise = &.{} };
    if (!r.at(.@"if")) return .{ .condition = c, .then = then, .otherwise = try body(r) };
    const more = try r.arena.alloc(Statement, 1);
    more[0] = try statement(r);
    return .{ .condition = c, .then = then, .otherwise = more };
}

fn condition(r: *Reader) Error!tree.Condition {
    if (!r.eat(.let)) return .{ .name = null, .value = try expressions.head(r) };
    const name = try r.smallName();
    try r.need(.@"=");
    return .{ .name = name, .value = try expressions.head(r) };
}

fn loop(r: *Reader) Error!tree.For {
    _ = r.take();
    const lent = r.eat(.@"&");
    const names = try commaNames(r);
    try r.need(.in);
    return .{ .lent = lent, .names = names, .of = try expressions.head(r), .body = try body(r) };
}

pub fn atLeave(r: *const Reader) bool {
    return r.atAny(&.{ .@"return", .@"break", .@"continue", .fail });
}
pub fn leave(r: *Reader) Error!tree.Leave {
    const word = r.take();
    var out: tree.Leave = .{ .value = null, .how = switch (word.tag) {
        .@"return" => .@"return",
        .@"break" => .@"break",
        .@"continue" => .@"continue",
        else => .fail,
    } };
    const has_value = (out.how == .@"return" or out.how == .fail) and !r.now().first and !r.atAny(&.{ .@"}", .@")", .@",", .end });
    if (!has_value) {
        if (out.how == .fail) return r.fail("say what went wrong");
        return out;
    }
    const from = r.now().span.from;
    const first = try expressions.expression(r);
    out.value = first;
    if (r.deep > 0 or !r.at(.@",")) return out;
    // `return at, true` gives back two values.
    var values: std.ArrayList(tree.Argument) = .empty;
    try values.append(r.arena, .{ .name = null, .value = first });
    while (r.eat(.@",")) try values.append(r.arena, .{ .name = null, .value = try expressions.expression(r) });
    out.value = try r.keep(Expr{ .is = .{ .tuple = .{ .values = values.items, .unit = "" } }, .span = r.since(from) });
    return out;
}
