//! What stands after the dot.
const std = @import("std");
const tree = @import("../tree.zig");
const declarations = @import("declarations.zig");
const interfaces = @import("interfaces.zig");
const kinds = @import("kinds.zig");
const program = @import("program.zig");
const things = @import("things.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Given = program.Given;
const Number = @import("number.zig").Number;
const Scope = program.Scope;
const Type = @import("types.zig").Type;

pub const Found = union(enum) {
    /// Its place in the struct.
    field: usize,
    /// `x`, `y`, `z` or `w` of a `vec4`.
    part: usize,
    /// What every case of an enum has.
    case_field: usize,
    /// Its place in the interface.
    promise: usize,
    /// Its place among what a thing holds.
    thing_field: usize,
    /// Its place among the states of a thing.
    state: usize,
    /// Only from inside of that state.
    state_field: struct { state: usize, index: usize },
    /// The value that a thing gave its kind.
    setting: usize,
    /// What the kind gives all of its things.
    offer: usize,
    /// Reached from outside only.
    handler,
    remove,
    /// In something that the type uses.
    through: struct { step: *const Found, then: *const Found },
    /// Two that are used both have it.
    clash: [2][]const u8,
    member: Member,

    pub const Member = struct { declared: program.Function.Declared, scope: Scope, public: bool };
};

pub fn find(checker: *Checker, type_: *const Type, name: []const u8) Error!?Found {
    switch (type_.is) {
        .structure => |structure| {
            try declarations.readyStruct(checker, structure);
            if (structure.fieldIndex(name)) |index| return .{ .field = index };
            if (inList(structure.declared.members, structure.scope, name)) |member| return member;
            return inUsed(checker, structure.fields, name, .field);
        },
        .enumeration => |enumeration| {
            try declarations.readyEnum(checker, enumeration);
            for (enumeration.has, 0..) |field, i| if (std.mem.eql(u8, field.name, name)) return .{ .case_field = i };
            return inList(enumeration.declared.members, enumeration.scope, name);
        },
        .interface => |interface| {
            try interfaces.ready(checker, interface);
            for (interface.promises, 0..) |promise, i| if (std.mem.eql(u8, promise.name, name)) return .{ .promise = i };
            return null;
        },
        .thing => |thing| return inThing(checker, thing, name),
        .kind => |kind| {
            try kinds.ready(checker, kind);
            if (std.mem.eql(u8, name, "remove")) return .remove;
            if (kind.offerIndex(name)) |index| return .{ .offer = index };
            return if (kind.promiseIndex(name) != null) .handler else null;
        },
        else => {
            if (type_.number()) |number| if (partCalled(name, number)) |index| return .{ .part = index };
            for (try coreStructs(checker, type_)) |structure| {
                if (inList(structure.declared.members, structure.scope, name)) |member| return member;
            }
            return null;
        },
    }
}

/// Everybody may ask any thing of a kind for what the kind offers, however this one answers it.
pub fn isOffered(type_: *const Type, name: []const u8) bool {
    return type_.is == .thing and type_.is.thing.kind.offerIndex(name) != null;
}

fn partCalled(name: []const u8, number: Number) ?usize {
    if (number.wide == 1 or name.len != 1) return null;
    const index = std.mem.indexOfScalar(u8, "xyzw", name[0]) orelse return null;
    return if (index < number.wide) index else null;
}

fn inThing(checker: *Checker, thing: *program.Thing, name: []const u8) Error!?Found {
    try things.ready(checker, thing);
    if (thing.fields.fieldIndex(name)) |index| return .{ .thing_field = index };
    if (thing.states()) |states| if (states.caseIndex(name)) |index| return .{ .state = index };
    if (inList(thing.declared.members, thing.scope, name)) |member| return member;
    if (std.mem.eql(u8, name, "remove")) return .remove;

    for (thing.kind.settings, 0..) |setting, i| if (std.mem.eql(u8, setting.name, name)) return .{ .setting = i };
    for (thing.declared.members) |member| switch (member) {
        .handler => |handler| if (std.mem.eql(u8, handler.name.text, name)) return .handler,
        else => {},
    };
    // What is used may answer for the thing, except where only the library can.
    const offer = thing.kind.offerIndex(name);
    if (offer) |index| if (thing.kind.offers[index].isNative()) return .{ .offer = index };
    if (try inUsed(checker, thing.fields.fields, name, .thing_field)) |used| return used;
    return if (offer) |index| .{ .offer = index } else null;
}

/// Own names win, so this comes last.
fn inUsed(checker: *Checker, fields: []const program.Field, name: []const u8, comptime step: std.meta.Tag(Found)) Error!?Found {
    var found: ?Found = null;
    var from: []const u8 = "";
    for (fields, 0..) |field, i| {
        if (!field.using) continue;
        const then = try find(checker, field.type, name) orelse continue;
        if (found != null) return .{ .clash = .{ from, field.name } };
        from = field.name;
        found = .{ .through = .{
            .step = try checker.new(@unionInit(Found, @tagName(step), i)),
            .then = try checker.new(then),
        } };
    }
    return found;
}

/// What a state has can only be seen from inside of it, and by the thing itself.
pub fn inState(thing: *const program.Thing, state: usize, name: []const u8) ?Found {
    const inside = thing.states().?.cases[state].inside.?;
    if (inside.fieldIndex(name)) |index| return .{ .state_field = .{ .state = state, .index = index } };

    var index: usize = 0;
    for (thing.declared.members) |member| if (member == .state) {
        defer index += 1;
        if (index == state) return inList(member.state.members, things.inState(thing.scope, state), name);
    };
    return null;
}

fn inList(list: []const tree.Member, scope: Scope, name: []const u8) ?Found {
    for (list) |*member| switch (member.*) {
        .function => |*function| if (std.mem.eql(u8, function.name.text, name)) {
            return .{ .member = .{ .declared = .{ .function = function }, .scope = scope, .public = function.public } };
        },
        .field => |*field| if (std.mem.eql(u8, field.name.text, name) and (field.worked_out != null or field.native)) {
            return .{ .member = .{ .declared = .{ .value = field }, .scope = scope, .public = field.public } };
        },
        .handler, .state, .statement => {},
    };
    return null;
}

/// What `self` is in the struct `Text` of the core library: a `string`.
pub fn builtInOf(checker: *Checker, made: *const Type) Error!?*const Type {
    if (made.is != .structure or made.is.structure.scope.module != checker.core) return null;
    const name = made.is.structure.name;
    if (std.mem.eql(u8, name, "Text")) return try checker.types.of(.text);
    if (std.mem.eql(u8, name, "Letter")) return try checker.types.of(.letter);
    if (std.mem.eql(u8, name, "Bytes")) return try checker.types.list(try checker.types.number(byte));
    for (vector_names, 2..) |vector, wide| {
        if (!std.mem.eql(u8, name, vector)) continue;
        const given = made.is.structure.scope.given[0].is.type;
        const number = given.number() orelse return null;
        return try checker.types.number(number.sideBySide(@intCast(wide)));
    }
    return null;
}

const vector_names = [_][]const u8{ "Vec2", "Vec3", "Vec4" };

const byte = Number.called("u8").?;

/// The core library says what lists, texts, letters and numbers can do, in structs of these names. Some lists can do more
/// than others.
pub fn coreStructs(checker: *Checker, type_: *const Type) Error![]const *const program.Struct {
    const name: []const u8, const given: []const Given = switch (type_.is) {
        .text => .{ "Text", &.{} },
        .letter => .{ "Letter", &.{} },
        .range => |item| .{ "Range", &.{.{ .name = "T", .is = .{ .type = item } }} },
        .list => |item| return ofList(checker, item),
        .array => |array| if (array.cases) |cases| .{ "EachCase", &.{
            .{ .name = "C", .is = .{ .type = cases } },
            .{ .name = "T", .is = .{ .type = array.of } },
        } } else .{ "Array", &.{
            .{ .name = "T", .is = .{ .type = array.of } },
            .{ .name = "N", .is = .{ .number = array.size } },
        } },
        .map => |map| .{ "Map", &.{
            .{ .name = "K", .is = .{ .type = map.from } },
            .{ .name = "V", .is = .{ .type = map.to } },
        } },
        .number => |number| .{
            if (number.wide > 1) vector_names[number.wide - 2] else "Numeral",
            &.{.{ .name = "T", .is = .{ .type = try checker.types.number(number.part()) } }},
        },
        else => return &.{},
    };
    return checker.arena.dupe(*const program.Struct, &.{try coreStruct(checker, name, given)});
}

fn ofList(checker: *Checker, item: *const Type) Error![]const *const program.Struct {
    var all: std.ArrayList(*const program.Struct) = .empty;
    const given: []const Given = &.{.{ .name = "T", .is = .{ .type = item } }};
    try all.append(checker.arena, try coreStruct(checker, "List", given));
    if (item.number()) |number| {
        try all.append(checker.arena, try coreStruct(checker, "Numbers", given));
        if (number.sameKind(byte)) try all.append(checker.arena, try coreStruct(checker, "Bytes", &.{}));
    }
    return all.items;
}

fn coreStruct(checker: *Checker, name: []const u8, given: []const Given) Error!*const program.Struct {
    const declared = checker.core.names.get(name).?;
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    const kept = try checker.arena.dupe(Given, given);
    const found = try declarations.typeOfItem(checker, scope, declared, kept, declared.item.name().span);
    return found.?.is.structure;
}
