//! Reads what stands at the edge of a file.
const std = @import("std");
const tree = @import("../tree.zig");
const types = @import("types.zig");
const members = @import("members.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Tag = @import("reader.zig").Token.Tag;
const Error = @import("reader.zig").Error;

pub fn import(reader: *Reader) Error!tree.Import {
    try reader.need(.import);
    const from = reader.now().span.from;
    _ = try reader.smallName();
    var module = reader.since(from);
    var all = false;
    while (!all and reader.eat(.@".")) {
        if (reader.eat(.@"*")) {
            all = true;
        } else {
            _ = try reader.smallName();
            module = reader.since(from);
        }
    }

    var short: ?tree.Name = null;
    if (reader.follows(.as)) {
        _ = reader.take();
        short = try reader.smallName();
    }
    return .{ .module = .{ .text = reader.source.cut(module), .span = module }, .all = all, .short = short };
}

pub fn item(reader: *Reader) Error!tree.Item {
    const public = reader.eat(.@"pub");
    return .{ .public = public, .is = switch (reader.now().tag) {
        .@"const" => .{ .constant = try constant(reader, public) },
        .@"fn" => .{ .function = try members.function(reader, public, .must) },
        .@"struct" => .{ .structure = try structure(reader) },
        .@"enum" => .{ .enumeration = try enumeration(reader) },
        .name => if (reader.atWord("unit", &.{.name}))
            .{ .unit = try unit(reader) }
        else if (reader.atWord("interface", &.{.name}))
            .{ .interface = try interface(reader) }
        else if (reader.atWord("kind", &.{.name}))
            .{ .kind = try kind(reader) }
        else if (reader.atWord("native", &.{.@"fn"}) or members.atNativeOn(reader))
            .{ .function = try members.nativeFunction(reader, public) }
        else if (reader.atWord("native", &.{.@"struct"}))
            .{ .structure = try nativeStructure(reader) }
        else if (atNativeKind(reader))
            .{ .kind = try nativeKind(reader) }
        else if (reader.atWord("native", &.{.name}))
            .{ .value = try members.nativeField(reader, public) }
        else if (reader.next().tag == .@":" or reader.next().tag == .@"=>")
            .{ .value = try value(reader, public) }
        else if (reader.atWord("on", &.{.name}))
            return reader.fail("only a thing has an on. What is outside is a fn, also when it waits")
        else
            .{ .thing = try thing(reader) },
        .let, .@"var" => return reader.fail("only a const can stand outside, because nothing is shared by everybody"),
        else => return reader.fail("wanted something like fn, struct or const"),
    } };
}

fn constant(reader: *Reader, public: bool) Error!tree.Field {
    _ = reader.take();
    var field = try members.field(reader);
    field.public = public;
    return field;
}

fn value(reader: *Reader, public: bool) Error!tree.Field {
    const from = reader.now().span.from;
    var field = try members.field(reader);
    field.public = public;
    if (field.worked_out == null) return reader.refuse(from, "only a const can stand outside, because nothing is shared by everybody");
    if (public and field.type == null) return reader.refuse(from, "what is public says its type");
    return field;
}

fn nativeStructure(reader: *Reader) Error!tree.Struct {
    _ = reader.take();
    var found = try structure(reader);
    found.native = true;
    return found;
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
        .generics = try members.generics(reader),
        .follows = try followed(reader),
        .members = try reader.block(tree.Member, members.member),
    };
}

fn interface(reader: *Reader) Error!tree.Interface {
    _ = reader.take();
    return .{
        .name = try reader.bigName(),
        .generics = try members.generics(reader),
        .follows = try followed(reader),
        .members = try reader.block(tree.Member, promised),
    };
}

fn promised(reader: *Reader) Error!tree.Member {
    if (reader.at(.@"fn")) return .{ .function = try members.function(reader, false, .may) };
    return .{ .field = try members.field(reader) };
}

/// The types after `:`, which a struct, an interface or an enum promises to be like.
fn followed(reader: *Reader) Error![]const *const tree.Type {
    if (!reader.eat(.@":")) return &.{};
    var found: std.ArrayList(*const tree.Type) = .empty;
    while (true) {
        try found.append(reader.arena, try types.plain(reader));
        if (!reader.eat(.@",")) return found.items;
    }
}

fn enumeration(reader: *Reader) Error!tree.Enum {
    _ = reader.take();
    const name = try reader.bigName();
    const generics = try members.generics(reader);
    const has = try members.fieldsInBrackets(reader);
    const follows = try followed(reader);
    const lines = try reader.block(EnumLine, if (has.len > 0) enumLineWithValues else enumLineWithFields);

    var cases: std.ArrayList(tree.Enum.Case) = .empty;
    var others: std.ArrayList(tree.Member) = .empty;
    for (lines) |line| switch (line) {
        .cases => |some| try cases.appendSlice(reader.arena, some),
        .member => |member| try others.append(reader.arena, member),
    };
    if (cases.items.len == 0) return reader.refuse(name.span.from, "an enum has at least one case. One that carries something is written as value(is: int)");
    return .{ .name = name, .generics = generics, .has = has, .follows = follows, .cases = cases.items, .members = others.items };
}

/// Cases, or something that every case can answer.
const EnumLine = union(enum) { cases: []const tree.Enum.Case, member: tree.Member };

/// The enum says what each case has, so a case gives the values.
fn enumLineWithValues(reader: *Reader) Error!EnumLine {
    if (atEnumMember(reader)) return .{ .member = try members.member(reader) };
    return .{ .cases = try casesOnLine(reader, caseWithValues) };
}

fn caseWithValues(reader: *Reader) Error!tree.Enum.Case {
    const name = try reader.smallName();
    if (!reader.eat(.@"(")) return .{ .name = name };
    return .{ .name = name, .values = try reader.list(tree.Argument, .@")", expressions.argument) };
}

fn enumLineWithFields(reader: *Reader) Error!EnumLine {
    if (atEnumMember(reader)) return .{ .member = try members.member(reader) };
    return .{ .cases = try casesOnLine(reader, caseWithFields) };
}

fn caseWithFields(reader: *Reader) Error!tree.Enum.Case {
    const name = try reader.smallName();
    const has_values = reader.at(.@"(") and isValue(reader.next().tag);
    if (has_values) return reader.refuse(name.span.from, "what every case has is said behind the name of the enum, as in enum Planet(mass: float)");
    return .{ .name = name, .carries = try members.fieldsInBrackets(reader) };
}

fn isValue(tag: Tag) bool {
    return switch (tag) {
        .number, .text, .letter, .@"-", .true, .false, .null => true,
        else => false,
    };
}

/// Short ones may share a line.
fn casesOnLine(reader: *Reader, comptime case: fn (*Reader) Error!tree.Enum.Case) Error![]const tree.Enum.Case {
    var cases: std.ArrayList(tree.Enum.Case) = .empty;
    try cases.append(reader.arena, try case(reader));
    while (reader.eat(.@",")) try cases.append(reader.arena, try case(reader));
    return cases.items;
}

fn atEnumMember(reader: *const Reader) bool {
    const at_field = reader.at(.name) and (reader.next().tag == .@":" or reader.next().tag == .@"=>");
    return at_field or reader.atAny(&.{ .@"fn", .@"pub" });
}

fn atNativeKind(reader: *const Reader) bool {
    if (!reader.atWord("native", &.{.name})) return false;
    var ahead = reader.*;
    _ = ahead.take();
    return ahead.atWord("kind", &.{.name});
}

fn nativeKind(reader: *Reader) Error!tree.Kind {
    _ = reader.take();
    var found = try kind(reader);
    found.native = true;
    return found;
}

fn kind(reader: *Reader) Error!tree.Kind {
    _ = reader.take();
    const name = try reader.smallName();
    const receives = try members.fieldsInBrackets(reader);
    const lines = try reader.block(KindLine, kindLine);

    var handlers: std.ArrayList(tree.Handler) = .empty;
    var others: std.ArrayList(tree.Member) = .empty;
    for (lines) |line| switch (line) {
        .handler => |handler| try handlers.append(reader.arena, handler),
        .member => |member| try others.append(reader.arena, member),
    };
    return .{ .name = name, .receives = receives, .handlers = handlers.items, .members = others.items };
}

/// What reaches a thing of the kind, or what each of them has.
const KindLine = union(enum) { handler: tree.Handler, member: tree.Member };

fn kindLine(reader: *Reader) Error!KindLine {
    if (reader.atWord("on", &.{.name})) return .{ .handler = try members.handlerHead(reader) };
    if (reader.atWord("native", &.{ .name, .@"fn" })) return .{ .member = try members.member(reader) };
    return .{ .member = try promised(reader) };
}

fn thing(reader: *Reader) Error!tree.Thing {
    const word = try reader.smallName();
    const name = try reader.bigName();
    const brackets: ThingBrackets = if (reader.eat(.@"(")) try thingBrackets(reader) else .{};
    const inside = if (reader.follows(.@"{")) try reader.block(tree.Member, members.member) else &.{};
    return .{ .kind = word, .name = name, .receives = brackets.receives, .values = brackets.values, .members = inside };
}

const ThingBrackets = struct { receives: []const tree.Field = &.{}, values: []const tree.Argument = &.{} };

/// `room: Room` and `max: 64` look alike until the end, so the first way is tried and the second is used
/// when it does not fit.
fn thingBrackets(reader: *Reader) Error!ThingBrackets {
    const start = reader.position;
    const known_mistakes = reader.mistakes.list.items.len;
    const receives = reader.list(tree.Field, .@")", members.received) catch |failure| switch (failure) {
        error.OutOfMemory => return failure,
        error.Mistake => {
            reader.position = start;
            reader.mistakes.list.shrinkRetainingCapacity(known_mistakes);
            return .{ .values = try reader.list(tree.Argument, .@")", expressions.argument) };
        },
    };
    return .{ .receives = receives };
}
