//! Reads what stands at the edge of a file, and what types and things are made of.
const std = @import("std");
const tree = @import("../tree.zig");
const reader = @import("reader.zig");
const types = @import("types.zig");
const code = @import("code.zig");
const expressions = @import("expressions.zig");
const Reader = reader.Reader;
const Error = reader.Error;

pub fn import(r: *Reader) Error!tree.Import {
    try r.need(.import);
    const from = r.now().span.from;
    _ = try r.smallName();
    var module = r.since(from);
    var all = false;
    while (!all and r.eat(.@".")) {
        if (r.eat(.@"*")) all = true else {
            _ = try r.smallName();
            module = r.since(from);
        }
    }
    const short = if (r.follows(.as)) blk: {
        _ = r.take();
        break :blk try r.smallName();
    } else null;
    return .{ .module = .{ .text = r.source.cut(module), .span = module }, .all = all, .short = short };
}

pub fn item(r: *Reader) Error!tree.Item {
    const public = r.eat(.@"pub");
    return .{ .public = public, .is = switch (r.now().tag) {
        .@"const" => .{ .constant = try constant(r, public) },
        .@"fn" => .{ .function = try function(r, public, .must) },
        .@"struct" => .{ .structure = try structure(r) },
        .@"enum" => .{ .enumeration = try enumeration(r) },
        .name => if (r.atWord("unit", &.{.name}))
            .{ .unit = try unit(r) }
        else if (r.atWord("interface", &.{.name}))
            .{ .interface = try interface(r) }
        else if (r.atWord("kind", &.{.name}))
            .{ .kind = try kind(r) }
        else if (r.atWord("native", &.{.@"fn"}))
            .{ .function = try native(r, public) }
        else if (r.atWord("native", &.{.name}))
            .{ .native = try nativeField(r, public) }
        else
            .{ .thing = try thing(r) },
        .let, .@"var" => return r.fail("only a const can stand outside, because nothing is shared by everybody"),
        else => return r.fail("wanted something like fn, struct or const"),
    } };
}

fn constant(r: *Reader, public: bool) Error!tree.Field {
    _ = r.take();
    var f = try field(r);
    f.public = public;
    return f;
}

fn native(r: *Reader, public: bool) Error!tree.Function {
    _ = r.take();
    var f = try function(r, public, .never);
    f.native = true;
    return f;
}
fn nativeField(r: *Reader, public: bool) Error!tree.Field {
    _ = r.take();
    var f = try field(r);
    f.public = public;
    return f;
}

fn unit(r: *Reader) Error!tree.Unit {
    _ = r.take();
    var names: std.ArrayList(tree.Name) = .empty;
    try names.append(r.arena, try r.name());
    if (r.eat(.@"=")) return .{ .names = names.items, .value = try expressions.expression(r) };
    while (r.eat(.@",")) try names.append(r.arena, try r.name());
    return .{ .names = names.items, .type = if (r.eat(.@":")) try types.full(r) else null };
}

fn structure(r: *Reader) Error!tree.Struct {
    _ = r.take();
    return .{
        .name = try r.bigName(),
        .generics = try generics(r),
        .follows = try followed(r),
        .members = try r.block(tree.Member, member),
    };
}

fn interface(r: *Reader) Error!tree.Interface {
    _ = r.take();
    return .{
        .name = try r.bigName(),
        .generics = try generics(r),
        .follows = try followed(r),
        .members = try r.block(tree.Member, promised),
    };
}
fn promised(r: *Reader) Error!tree.Member {
    if (r.at(.@"fn")) return .{ .function = try function(r, false, .may) };
    return .{ .field = try field(r) };
}

fn enumeration(r: *Reader) Error!tree.Enum {
    _ = r.take();
    const name = try r.bigName();
    const kinds = try generics(r);
    const has = if (r.eat(.@"(")) try r.list(tree.Field, .@")", field) else &.{};
    const follows = try followed(r);
    const lines = try r.block(EnumLine, if (has.len > 0) enumLine(true) else enumLine(false));
    var cases: std.ArrayList(tree.Enum.Case) = .empty;
    var members: std.ArrayList(tree.Member) = .empty;
    for (lines) |line| switch (line) {
        .case => |c| try cases.append(r.arena, c),
        .member => |m| try members.append(r.arena, m),
    };
    return .{ .name = name, .generics = kinds, .has = has, .follows = follows, .cases = cases.items, .members = members.items };
}
const EnumLine = union(enum) { case: tree.Enum.Case, member: tree.Member };

/// A case, or something that every case can answer. When the enum says what each case has, a case gives the values.
fn enumLine(comptime given: bool) fn (*Reader) Error!EnumLine {
    return struct {
        fn line(r: *Reader) Error!EnumLine {
            if (r.atAny(&.{ .@"fn", .@"pub" }) or (r.at(.name) and (r.next().tag == .@":" or r.next().tag == .@"=>")))
                return .{ .member = try member(r) };
            const name = try r.smallName();
            if (!r.eat(.@"(")) return .{ .case = .{ .name = name } };
            if (given) return .{ .case = .{ .name = name, .values = try r.list(tree.Argument, .@")", expressions.argument) } };
            return .{ .case = .{ .name = name, .carries = try r.list(tree.Field, .@")", field) } };
        }
    }.line;
}

fn kind(r: *Reader) Error!tree.Kind {
    _ = r.take();
    return .{
        .name = try r.smallName(),
        .receives = if (r.eat(.@"(")) try r.list(tree.Field, .@")", field) else &.{},
        .handlers = try r.block(tree.Handler, promisedHandler),
    };
}
fn promisedHandler(r: *Reader) Error!tree.Handler {
    if (!r.atWord("on", &.{.name})) return r.fail("wanted on");
    return handlerHead(r);
}

fn thing(r: *Reader) Error!tree.Thing {
    const word = try r.smallName();
    const name = try r.bigName();
    var receives: []const tree.Field = &.{};
    var values: []const tree.Argument = &.{};
    if (r.eat(.@"(")) {
        // `room: Room` and `max: 64` look alike until the end, so the first way is tried and the second is used
        // when it does not fit.
        const start = r.i;
        const known = r.mistakes.list.items.len;
        if (r.list(tree.Field, .@")", received)) |list| receives = list else |e| {
            if (e != error.Mistake) return e;
            r.i = start;
            r.mistakes.list.shrinkRetainingCapacity(known);
            values = try r.list(tree.Argument, .@")", expressions.argument);
        }
    }
    const members = if (r.follows(.@"{")) try r.block(tree.Member, member) else &.{};
    return .{ .kind = word, .name = name, .receives = receives, .values = values, .members = members };
}

pub fn member(r: *Reader) Error!tree.Member {
    const from = r.now().span.from;
    const public = r.eat(.@"pub");
    if (r.at(.@"fn")) return .{ .function = try function(r, public, .must) };
    const open = public and r.eat(.@"var");
    const using = r.atWord("using", &.{.name});
    if (using) _ = r.take();
    const is_field = r.at(.name) and switch (r.next().tag) {
        .@":", .@"=", .@"=>" => true,
        else => false,
    };
    if (is_field) {
        var f = try field(r);
        if (public and f.worked_out != null and f.type == null) return r.refuse(from, "what is public says its type");
        f.public = public;
        f.open = open;
        f.using = using;
        return .{ .field = f };
    }
    if (public or using) return r.fail("wanted a field or a function");
    if (r.atWord("state", &.{.name})) return .{ .state = try state(r) };
    if (r.atWord("on", &.{.name})) return .{ .handler = try handler(r) };
    if (r.at(.name) and (r.next().first or r.next().tag == .@"}")) {
        _ = r.take();
        return r.fail("a field has a type or a value");
    }
    return .{ .statement = try code.statement(r) };
}

fn state(r: *Reader) Error!tree.State {
    _ = r.take();
    return .{
        .name = try r.smallName(),
        .carries = if (r.eat(.@"(")) try r.list(tree.Field, .@")", field) else &.{},
        .members = try r.block(tree.Member, member),
    };
}

pub fn handler(r: *Reader) Error!tree.Handler {
    var h = try handlerHead(r);
    h.body = try code.body(r);
    return h;
}
fn handlerHead(r: *Reader) Error!tree.Handler {
    _ = r.take();
    const name = try r.smallName();
    if (r.follows(.@"(") and r.next().tag == .@")") return r.fail("a handler that receives nothing has no brackets");
    const receives = if (r.follows(.@"(")) blk: {
        _ = r.take();
        break :blk try r.list(tree.Field, .@")", receivedOrNamed);
    } else &.{};
    return .{ .name = name, .receives = receives, .gives = if (r.eat(.@"->")) try types.full(r) else null, .body = &.{} };
}

/// `damage: int`, or a value that it must be: `on after(3s)`.
fn received(r: *Reader) Error!tree.Field {
    if (r.at(.name)) return field(r);
    return .{ .name = .{ .text = "", .span = r.now().span }, .value = try expressions.expression(r) };
}
fn receivedOrNamed(r: *Reader) Error!tree.Field {
    if (r.at(.name) and (r.next().tag == .@"," or r.next().tag == .@")")) return .{ .name = try r.smallName() };
    return received(r);
}

/// `name: Type`, `name = value`, `name: Type = value` or `name => value`.
pub fn field(r: *Reader) Error!tree.Field {
    const using = r.atWord("using", &.{.name});
    if (using) _ = r.take();
    const unnamed = r.at(.name) and std.mem.eql(u8, r.textOf(r.now()), "_") and r.next().tag == .name;
    if (unnamed) _ = r.take();
    var f: tree.Field = .{ .name = try r.smallName(), .using = using, .unnamed = unnamed };
    if (r.eat(.@":")) f.type = try types.full(r);
    if (r.eat(.@"=")) f.value = try expressions.expression(r) else if (r.eat(.@"=>")) f.worked_out = try expressions.expression(r);
    if (f.type == null and f.value == null and f.worked_out == null) return r.fail("wanted a type or a value");
    return f;
}

fn generics(r: *Reader) Error![]const tree.Generic {
    if (!r.eat(.@"<")) return &.{};
    return r.list(tree.Generic, .@">", generic);
}
fn generic(r: *Reader) Error!tree.Generic {
    return .{ .name = try r.bigName(), .type = if (r.eat(.@":")) try types.full(r) else null };
}
fn followed(r: *Reader) Error![]const *const tree.Type {
    if (!r.eat(.@":")) return &.{};
    var out: std.ArrayList(*const tree.Type) = .empty;
    while (true) {
        try out.append(r.arena, try types.plain(r));
        if (!r.eat(.@",")) return out.items;
    }
}

const HasBody = enum { must, may, never };
pub fn function(r: *Reader, public: bool, has_body: HasBody) Error!tree.Function {
    const from = r.now().span.from;
    try r.need(.@"fn");
    const name = if (r.atAny(&.{ .@"+", .@"-", .@"*", .@"/", .@"<" })) blk: {
        const sign = r.take();
        break :blk tree.Name{ .text = r.textOf(sign), .span = sign.span };
    } else try r.smallName();
    var f: tree.Function = .{ .name = name, .public = public, .generics = try generics(r), .receives = undefined, .gives = null, .body = null };
    try r.need(.@"(");
    f.receives = try r.list(tree.Field, .@")", field);
    if (r.eat(.@"->")) f.gives = try types.full(r);
    if (has_body == .never) return f;
    if (r.at(.@"=>")) {
        if (public and f.gives == null) return r.refuse(from, "a public function says what it returns");
        _ = r.take();
        f.body = .{ .value = try expressions.expression(r) };
    } else if (has_body == .must or r.follows(.@"{")) f.body = .{ .block = try code.body(r) };
    return f;
}
