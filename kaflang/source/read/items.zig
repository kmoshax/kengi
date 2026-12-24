//! Reads what stands at the edge of a file, and what types and things are made of.
const std = @import("std");
const tree = @import("../tree.zig");
const types = @import("types.zig");
const code = @import("code.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;

pub fn import(reader: *Reader) Error!tree.Import {
    try reader.need(.import);
    const from = reader.now().span.from;
    _ = try reader.smallName();
    var module = reader.since(from);
    var all = false;
    while (!all and reader.eat(.@".")) {
        if (reader.eat(.@"*")) all = true else {
            _ = try reader.smallName();
            module = reader.since(from);
        }
    }
    const short = if (reader.follows(.as)) blk: {
        _ = reader.take();
        break :blk try reader.smallName();
    } else null;
    return .{ .module = .{ .text = reader.source.cut(module), .span = module }, .all = all, .short = short };
}

pub fn item(reader: *Reader) Error!tree.Item {
    const public = reader.eat(.@"pub");
    return .{ .public = public, .is = switch (reader.now().tag) {
        .@"const" => .{ .constant = try constant(reader, public) },
        .@"fn" => .{ .function = try function(reader, public, .must) },
        .@"struct" => .{ .structure = try structure(reader) },
        .@"enum" => .{ .enumeration = try enumeration(reader) },
        .name => if (reader.atWord("unit", &.{.name}))
            .{ .unit = try unit(reader) }
        else if (reader.atWord("interface", &.{.name}))
            .{ .interface = try interface(reader) }
        else if (reader.atWord("kind", &.{.name}))
            .{ .kind = try kind(reader) }
        else if (reader.atWord("native", &.{.@"fn"}))
            .{ .function = try native(reader, public) }
        else if (reader.atWord("native", &.{.name}))
            .{ .native = try nativeField(reader, public) }
        else
            .{ .thing = try thing(reader) },
        .let, .@"var" => return reader.fail("only a const can stand outside, because nothing is shared by everybody"),
        else => return reader.fail("wanted something like fn, struct or const"),
    } };
}

fn constant(reader: *Reader, public: bool) Error!tree.Field {
    _ = reader.take();
    var f = try field(reader);
    f.public = public;
    return f;
}

fn native(reader: *Reader, public: bool) Error!tree.Function {
    _ = reader.take();
    var f = try function(reader, public, .never);
    f.native = true;
    return f;
}

fn nativeField(reader: *Reader, public: bool) Error!tree.Field {
    _ = reader.take();
    var f = try field(reader);
    f.public = public;
    return f;
}

fn unit(reader: *Reader) Error!tree.Unit {
    _ = reader.take();
    var names: std.ArrayList(tree.Name) = .empty;
    try names.append(reader.arena, try reader.name());
    if (reader.eat(.@"=")) return .{ .names = names.items, .value = try expressions.expression(reader) };
    while (reader.eat(.@",")) try names.append(reader.arena, try reader.name());
    return .{ .names = names.items, .type = if (reader.eat(.@":")) try types.full(reader) else null };
}

fn structure(reader: *Reader) Error!tree.Struct {
    _ = reader.take();
    return .{
        .name = try reader.bigName(),
        .generics = try generics(reader),
        .follows = try followed(reader),
        .members = try reader.block(tree.Member, member),
    };
}

fn interface(reader: *Reader) Error!tree.Interface {
    _ = reader.take();
    return .{
        .name = try reader.bigName(),
        .generics = try generics(reader),
        .follows = try followed(reader),
        .members = try reader.block(tree.Member, promised),
    };
}

fn promised(reader: *Reader) Error!tree.Member {
    if (reader.at(.@"fn")) return .{ .function = try function(reader, false, .may) };
    return .{ .field = try field(reader) };
}

fn enumeration(reader: *Reader) Error!tree.Enum {
    _ = reader.take();
    const name = try reader.bigName();
    const kinds = try generics(reader);
    const has = if (reader.eat(.@"(")) try reader.list(tree.Field, .@")", field) else &.{};
    const follows = try followed(reader);
    const lines = try reader.block(EnumLine, if (has.len > 0) enumLine(true) else enumLine(false));
    var cases: std.ArrayList(tree.Enum.Case) = .empty;
    var members: std.ArrayList(tree.Member) = .empty;
    for (lines) |line| switch (line) {
        .case => |c| try cases.append(reader.arena, c),
        .member => |m| try members.append(reader.arena, m),
    };
    return .{ .name = name, .generics = kinds, .has = has, .follows = follows, .cases = cases.items, .members = members.items };
}
const EnumLine = union(enum) { case: tree.Enum.Case, member: tree.Member };

/// A case, or something that every case can answer. When the enum says what each case has, a case gives the values.
fn enumLine(comptime given: bool) fn (*Reader) Error!EnumLine {
    return struct {
        fn line(reader: *Reader) Error!EnumLine {
            if (reader.atAny(&.{ .@"fn", .@"pub" }) or (reader.at(.name) and (reader.next().tag == .@":" or reader.next().tag == .@"=>")))
                return .{ .member = try member(reader) };
            const name = try reader.smallName();
            if (!reader.eat(.@"(")) return .{ .case = .{ .name = name } };
            if (given) return .{ .case = .{ .name = name, .values = try reader.list(tree.Argument, .@")", expressions.argument) } };
            return .{ .case = .{ .name = name, .carries = try reader.list(tree.Field, .@")", field) } };
        }
    }.line;
}

fn kind(reader: *Reader) Error!tree.Kind {
    _ = reader.take();
    return .{
        .name = try reader.smallName(),
        .receives = if (reader.eat(.@"(")) try reader.list(tree.Field, .@")", field) else &.{},
        .handlers = try reader.block(tree.Handler, promisedHandler),
    };
}

fn promisedHandler(reader: *Reader) Error!tree.Handler {
    if (!reader.atWord("on", &.{.name})) return reader.fail("wanted on");
    return handlerHead(reader);
}

fn thing(reader: *Reader) Error!tree.Thing {
    const word = try reader.smallName();
    const name = try reader.bigName();
    var receives: []const tree.Field = &.{};
    var values: []const tree.Argument = &.{};
    if (reader.eat(.@"(")) {
        // `room: Room` and `max: 64` look alike until the end, so the first way is tried and the second is used
        // when it does not fit.
        const start = reader.i;
        const known = reader.mistakes.list.items.len;
        if (reader.list(tree.Field, .@")", received)) |list| receives = list else |e| {
            if (e != error.Mistake) return e;
            reader.i = start;
            reader.mistakes.list.shrinkRetainingCapacity(known);
            values = try reader.list(tree.Argument, .@")", expressions.argument);
        }
    }
    const members = if (reader.follows(.@"{")) try reader.block(tree.Member, member) else &.{};
    return .{ .kind = word, .name = name, .receives = receives, .values = values, .members = members };
}

pub fn member(reader: *Reader) Error!tree.Member {
    const from = reader.now().span.from;
    const public = reader.eat(.@"pub");
    if (reader.at(.@"fn")) return .{ .function = try function(reader, public, .must) };
    const open = public and reader.eat(.@"var");
    const using = reader.atWord("using", &.{.name});
    if (using) _ = reader.take();
    const is_field = reader.at(.name) and switch (reader.next().tag) {
        .@":", .@"=", .@"=>" => true,
        else => false,
    };
    if (is_field) {
        var f = try field(reader);
        if (public and f.worked_out != null and f.type == null) return reader.refuse(from, "what is public says its type");
        f.public = public;
        f.open = open;
        f.using = using;
        return .{ .field = f };
    }
    if (public or using) return reader.fail("wanted a field or a function");
    if (reader.atWord("state", &.{.name})) return .{ .state = try state(reader) };
    if (reader.atWord("on", &.{.name})) return .{ .handler = try handler(reader) };
    if (reader.at(.name) and (reader.next().first or reader.next().tag == .@"}")) {
        _ = reader.take();
        return reader.fail("a field has a type or a value");
    }
    return .{ .statement = try code.statement(reader) };
}

fn state(reader: *Reader) Error!tree.State {
    _ = reader.take();
    return .{
        .name = try reader.smallName(),
        .carries = if (reader.eat(.@"(")) try reader.list(tree.Field, .@")", field) else &.{},
        .members = try reader.block(tree.Member, member),
    };
}

pub fn handler(reader: *Reader) Error!tree.Handler {
    var h = try handlerHead(reader);
    h.body = try code.body(reader);
    return h;
}

fn handlerHead(reader: *Reader) Error!tree.Handler {
    _ = reader.take();
    const name = try reader.smallName();
    if (reader.follows(.@"(") and reader.next().tag == .@")") return reader.fail("a handler that receives nothing has no brackets");
    const receives = if (reader.follows(.@"(")) blk: {
        _ = reader.take();
        break :blk try reader.list(tree.Field, .@")", receivedOrNamed);
    } else &.{};
    return .{ .name = name, .receives = receives, .gives = if (reader.eat(.@"->")) try types.full(reader) else null, .body = &.{} };
}

/// `damage: int`, or a value that it must be: `on after(3s)`.
fn received(reader: *Reader) Error!tree.Field {
    if (reader.at(.name)) return field(reader);
    return .{ .name = .{ .text = "", .span = reader.now().span }, .value = try expressions.expression(reader) };
}

fn receivedOrNamed(reader: *Reader) Error!tree.Field {
    if (reader.at(.name) and (reader.next().tag == .@"," or reader.next().tag == .@")")) return .{ .name = try reader.smallName() };
    return received(reader);
}

/// `name: Type`, `name = value`, `name: Type = value` or `name => value`.
pub fn field(reader: *Reader) Error!tree.Field {
    const using = reader.atWord("using", &.{.name});
    if (using) _ = reader.take();
    const unnamed = reader.at(.name) and std.mem.eql(u8, reader.textOf(reader.now()), "_") and reader.next().tag == .name;
    if (unnamed) _ = reader.take();
    var f: tree.Field = .{ .name = try reader.smallName(), .using = using, .unnamed = unnamed };
    if (reader.eat(.@":")) f.type = try types.full(reader);
    if (reader.eat(.@"=")) f.value = try expressions.expression(reader) else if (reader.eat(.@"=>")) f.worked_out = try expressions.expression(reader);
    if (f.type == null and f.value == null and f.worked_out == null) return reader.fail("wanted a type or a value");
    return f;
}

fn generics(reader: *Reader) Error![]const tree.Generic {
    if (!reader.eat(.@"<")) return &.{};
    return reader.list(tree.Generic, .@">", generic);
}

fn generic(reader: *Reader) Error!tree.Generic {
    return .{ .name = try reader.bigName(), .type = if (reader.eat(.@":")) try types.full(reader) else null };
}

fn followed(reader: *Reader) Error![]const *const tree.Type {
    if (!reader.eat(.@":")) return &.{};
    var out: std.ArrayList(*const tree.Type) = .empty;
    while (true) {
        try out.append(reader.arena, try types.plain(reader));
        if (!reader.eat(.@",")) return out.items;
    }
}

const HasBody = enum { must, may, never };

pub fn function(reader: *Reader, public: bool, has_body: HasBody) Error!tree.Function {
    const from = reader.now().span.from;
    try reader.need(.@"fn");
    const name = if (reader.atAny(&.{ .@"+", .@"-", .@"*", .@"/", .@"<" })) blk: {
        const sign = reader.take();
        break :blk tree.Name{ .text = reader.textOf(sign), .span = sign.span };
    } else try reader.smallName();
    var f: tree.Function = .{ .name = name, .public = public, .generics = try generics(reader), .receives = undefined, .gives = null, .body = null };
    try reader.need(.@"(");
    f.receives = try reader.list(tree.Field, .@")", field);
    if (reader.eat(.@"->")) f.gives = try types.full(reader);
    if (has_body == .never) return f;
    if (reader.at(.@"=>")) {
        if (public and f.gives == null) return reader.refuse(from, "a public function says what it returns");
        _ = reader.take();
        f.body = .{ .value = try expressions.expression(reader) };
    } else if (has_body == .must or reader.follows(.@"{")) f.body = .{ .block = try code.body(reader) };
    return f;
}
