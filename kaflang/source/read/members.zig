//! Reads what types and things are made of: fields, functions, handlers and states.
const std = @import("std");
const tree = @import("../tree.zig");
const types = @import("types.zig");
const code = @import("code.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const isBig = @import("reader.zig").isBig;

pub fn member(reader: *Reader) Error!tree.Member {
    const from = reader.now().span.from;
    const public = reader.eat(.@"pub");
    if (reader.at(.@"fn")) return .{ .function = try function(reader, public, .must) };

    if (reader.atWord("native", &.{.@"fn"}) or atNativeOn(reader)) return .{ .function = try nativeFunction(reader, public) };
    if (reader.atWord("native", &.{.name})) return .{ .field = try nativeField(reader, public) };

    const open = public and reader.eat(.@"var");
    const using = reader.atWord("using", &.{.name});
    if (using) _ = reader.take();
    if (atField(reader)) {
        var found = try field(reader);
        const hides_type = found.worked_out != null and found.type == null;
        if (public and hides_type) return reader.refuse(from, "what is public says its type");
        found.public = public;
        found.open = open;
        found.using = using;
        return .{ .field = found };
    }
    if (public) try refusePublic(reader, from);
    if (public or using) return reader.fail("wanted a field or a function");

    if (reader.atWord("state", &.{.name})) return .{ .state = try state(reader) };
    if (reader.atWord("on", &.{.name})) return .{ .handler = try handler(reader) };

    const only_name = reader.at(.name) and (reader.next().first or reader.next().tag == .@"}");
    if (only_name) {
        _ = reader.take();
        return reader.fail("a field has a type or a value");
    }
    return .{ .statement = try code.statement(reader) };
}

/// What everybody sees or nobody does, whoever writes `pub` before it.
fn refusePublic(reader: *Reader, from: u32) Error!void {
    if (reader.atWord("on", &.{.name})) return reader.refuse(from, "on is what others reach anyway, so it needs no pub");
    if (!reader.atWord("state", &.{.name})) return;
    return reader.refuse(from, "a state belongs to its thing alone. Others ask something that is pub, such as pub isOpen: bool => state == .open");
}

/// `native fn count()`, or `native on read()` for something that takes long.
pub fn nativeFunction(reader: *Reader, public: bool) Error!tree.Function {
    _ = reader.take();
    const waits = !reader.at(.@"fn");
    _ = reader.take();
    var found = try functionHead(reader, public, .never);
    found.native = true;
    found.waits = waits;
    return found;
}

pub fn atNativeOn(reader: *const Reader) bool {
    if (!reader.atWord("native", &.{.name})) return false;
    var ahead = reader.*;
    _ = ahead.take();
    return ahead.atWord("on", &.{.name});
}

pub fn nativeField(reader: *Reader, public: bool) Error!tree.Field {
    _ = reader.take();
    var found = try field(reader);
    found.native = true;
    found.public = public;
    return found;
}

fn atField(reader: *const Reader) bool {
    return reader.at(.name) and switch (reader.next().tag) {
        .@":", .@"=", .@"=>" => true,
        else => false,
    };
}

fn state(reader: *Reader) Error!tree.State {
    _ = reader.take();
    return .{
        .name = try reader.smallName(),
        .carries = try fieldsInBrackets(reader),
        .members = try reader.block(tree.Member, member),
    };
}

pub fn handler(reader: *Reader) Error!tree.Handler {
    var found = try handlerHead(reader);
    found.body = try shortOrLong(reader);
    return found;
}

pub fn handlerHead(reader: *Reader) Error!tree.Handler {
    _ = reader.take();
    const name = try reader.smallName();
    const has_brackets = reader.follows(.@"(");
    if (has_brackets and reader.next().tag == .@")") return reader.fail("a handler that receives nothing has no brackets");

    var receives: []const tree.Field = &.{};
    if (has_brackets) {
        _ = reader.take();
        receives = try reader.list(tree.Field, .@")", receivedOrNamed);
    }
    const gives = if (reader.eat(.@"->")) try types.full(reader) else null;
    return .{ .name = name, .receives = receives, .gives = gives };
}

fn receivedOrNamed(reader: *Reader) Error!tree.Field {
    const only_name = reader.at(.name) and (reader.next().tag == .@"," or reader.next().tag == .@")");
    if (only_name) return .{ .name = try reader.smallName() };
    return received(reader);
}

/// `damage: int`, or a value that it must be: `on after(3s)`.
pub fn received(reader: *Reader) Error!tree.Field {
    if (reader.at(.name)) return field(reader);
    return .{ .name = .{ .text = "", .span = reader.now().span }, .value = try expressions.expression(reader) };
}

/// `(a: A, b: B)`, or nothing when there are no brackets.
pub fn fieldsInBrackets(reader: *Reader) Error![]const tree.Field {
    if (!reader.eat(.@"(")) return &.{};
    return reader.list(tree.Field, .@")", field);
}

/// `name: Type`, `name = value`, `name: Type = value` or `name => value`.
pub fn field(reader: *Reader) Error!tree.Field {
    if (reader.at(.self) or (reader.at(.@"&") and reader.next().tag == .self)) return reader.refuse(reader.now().span.from, "self is always there, and nobody has to receive it");
    const using = reader.atWord("using", &.{.name});
    if (using) _ = reader.take();
    const unnamed = reader.at(.name) and std.mem.eql(u8, reader.textOf(reader.now()), "_") and reader.next().tag == .name;
    if (unnamed) _ = reader.take();

    if (atTypeAlone(reader)) return reader.refuse(reader.now().span.from, "a name stands before the type, as in sizes: [int]");
    var found: tree.Field = .{ .name = try reader.smallName(), .using = using, .unnamed = unnamed };
    if (reader.eat(.@":")) found.type = try types.full(reader);
    if (reader.eat(.@"=")) {
        found.value = try expressions.expression(reader);
    } else if (reader.eat(.@"=>")) {
        found.worked_out = try expressions.expression(reader);
    }

    const says_nothing = found.type == null and found.value == null and found.worked_out == null;
    if (says_nothing) return reader.fail("wanted a type, as in size: int, or a value, as in size = 3");
    return found;
}

fn atTypeAlone(reader: *const Reader) bool {
    const at_big_name = reader.at(.name) and isBig(reader.textOf(reader.now()));
    const names_itself = reader.next().tag == .@":" or reader.next().tag == .@"=" or reader.next().tag == .@"=>";
    return reader.atAny(&.{ .@"[", .@"(", .@"fn" }) or (at_big_name and !names_itself);
}

pub fn generics(reader: *Reader) Error![]const tree.Generic {
    if (!reader.eat(.@"<")) return &.{};
    return reader.list(tree.Generic, .@">", generic);
}

fn generic(reader: *Reader) Error!tree.Generic {
    return .{ .name = try reader.bigName(), .type = if (reader.eat(.@":")) try types.full(reader) else null };
}

const HasBody = enum { must, may, never };

pub fn function(reader: *Reader, public: bool, has_body: HasBody) Error!tree.Function {
    const from = reader.now().span.from;
    try reader.need(.@"fn");
    var found = try functionHead(reader, public, has_body);
    if (has_body == .never) return found;

    const is_short = reader.at(.@"=>");
    if (is_short and public and found.gives == null) return reader.refuse(from, "a public function says what it returns");
    if (is_short or has_body == .must or reader.follows(.@"{")) found.body = try shortOrLong(reader);
    return found;
}

/// Everything before the body.
fn functionHead(reader: *Reader, public: bool, has_body: HasBody) Error!tree.Function {
    var found: tree.Function = .{
        .name = try functionName(reader),
        .generics = try generics(reader),
        .receives = undefined,
        .gives = null,
        .body = null,
        .public = public,
    };
    try reader.need(.@"(");
    const lends_self = has_body == .never and reader.at(.@"&") and reader.next().tag == .self;
    if (lends_self) {
        found.changes_self = true;
        reader.position += 2;
        if (!reader.at(.@")")) try reader.need(.@",");
    }
    found.receives = try reader.list(tree.Field, .@")", field);
    if (reader.eat(.@"->")) found.gives = try types.full(reader);
    const says_otherwise = found.gives == null and reader.sameLine() and reader.atAny(&.{ .@":", .name });
    if (says_otherwise) return reader.fail("what a function gives stands behind ->");
    return found;
}

fn shortOrLong(reader: *Reader) Error!tree.Body {
    if (reader.eat(.@"=>")) return .{ .value = try expressions.expression(reader) };
    return .{ .block = try code.body(reader) };
}

fn functionName(reader: *Reader) Error!tree.Name {
    const is_sign = reader.atAny(&.{ .@"+", .@"-", .@"*", .@"/", .@"<" });
    if (!is_sign) return reader.smallName();

    const sign = reader.takeAs(.name);
    return .{ .text = reader.textOf(sign), .span = sign.span };
}
