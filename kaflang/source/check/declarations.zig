//! Looks into structs, enums and interfaces, once for each set of types they are given.
const std = @import("std");
const tree = @import("../tree.zig");
const constants = @import("constants.zig");
const data = @import("data.zig");
const functions = @import("functions.zig");
const members = @import("members.zig");
const interfaces = @import("interfaces.zig");
const kinds = @import("kinds.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const things = @import("things.zig");
const units = @import("units.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Module = @import("modules.zig").Module;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

/// Also when nobody uses it. What is generic can only be checked once it is given types.
pub fn checkItem(checker: *Checker, declared: Module.Declared) Error!void {
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    switch (declared.item.is) {
        .unit => |unit| for (unit.names) |name| {
            _ = try units.called(checker, scope, name.text, name.span);
        },
        .constant => _ = try constants.constantOf(checker, declared),
        .value => |*field| _ = try functions.functionOf(checker, .{ .value = field }, scope, null),
        .function => |*function| {
            if (function.generics.len == 0) _ = try functions.functionOf(checker, .{ .function = function }, scope, null);
        },
        inline .structure, .enumeration, .interface => |declaration| {
            if (declaration.generics.len > 0) return;
            const made = (try typeOfItem(checker, scope, declared, &.{}, declaration.name.span)).?;
            try checkMembers(checker, made, try members.builtInOf(checker, made) orelse made);
        },
        .kind => try kinds.ready(checker, (try kinds.typeOf(checker, declared)).is.kind),
        .thing => _ = try things.typeOf(checker, declared),
    }
}

/// `owner` is what `self` is.
fn checkMembers(checker: *Checker, made: *const Type, owner: *const Type) Error!void {
    switch (made.is) {
        .structure => |structure| {
            try readyStruct(checker, structure);
            try checkFunctions(checker, structure.scope, owner, structure.declared.members);
            for (structure.follows) |followed| _ = try interfaces.answer(checker, followed, owner, structure.scope, structure.declared.name.span);
        },
        .enumeration => |enumeration| {
            try readyEnum(checker, enumeration);
            try checkFunctions(checker, enumeration.scope, owner, enumeration.declared.members);
            for (enumeration.follows) |followed| _ = try interfaces.answer(checker, followed, owner, enumeration.scope, enumeration.declared.name.span);
        },
        .interface => |interface| try interfaces.ready(checker, interface),
        else => unreachable,
    }
}

/// So that it is part of the program.
pub fn nameType(checker: *Checker, scope: Scope, item: *const tree.Item) Error!void {
    _ = try typeOfItem(checker, scope, .{ .item = item, .file = scope.file, .module = scope.module }, &.{}, item.name().span);
}

/// Handlers and states are looked at by whoever knows the thing.
pub fn checkFunctions(checker: *Checker, scope: Scope, owner: *const Type, list: []const tree.Member) Error!void {
    for (list) |*member| switch (member.*) {
        .function => |*function| if (function.generics.len == 0) {
            _ = try functions.functionOf(checker, .{ .function = function }, scope, owner);
        },
        .field => |*field| if (field.worked_out != null or field.native) {
            _ = try functions.functionOf(checker, .{ .value = field }, scope, owner);
        },
        .statement => |statement| return checker.fail(scope, statement.span, "wanted a field or a function", .{}),
        .handler, .state => if (!owner.isThing()) {
            return checker.fail(scope, nameOf(member.*).?.span, "only what is made with a kind has handlers and states", .{});
        },
    };
}

fn nameOf(member: tree.Member) ?tree.Name {
    return switch (member) {
        .statement => null,
        inline else => |named| named.name,
    };
}

/// Nothing when the name stands for something else.
pub fn typeOfItem(checker: *Checker, scope: Scope, declared: Module.Declared, given: []program.Given, span: Span) Error!?*const Type {
    const generics = switch (declared.item.is) {
        inline .structure, .enumeration, .interface => |declaration| declaration.generics,
        .kind => return try kinds.typeOf(checker, declared),
        .thing => return try things.typeOf(checker, declared),
        else => return null,
    };
    const inside: Scope = .{ .module = declared.module, .file = declared.file, .given = given };
    try fillGiven(checker, scope, inside, generics, given, span);

    const key = try checker.keyOf(declared.item, null, given, &.{});
    if (checker.types_made.get(key)) |known| return known;

    const made = switch (declared.item.is) {
        .structure => |*declaration| try make(checker, .structure, program.Struct, declaration, inside, &checker.program.structs),
        .enumeration => |*declaration| try make(checker, .enumeration, program.Enum, declaration, inside, &checker.program.enums),
        .interface => |*declaration| try make(checker, .interface, program.Interface, declaration, inside, &checker.program.interfaces),
        else => unreachable,
    };
    try checker.types_made.put(checker.arena, key, made);
    return made;
}

fn make(checker: *Checker, comptime tag: std.meta.Tag(Type.Is), comptime Made: type, declaration: anytype, scope: Scope, list: *std.ArrayList(*Made)) Error!*const Type {
    const made = try checker.new(Made{
        .name = try nameWithGiven(checker, declaration.name.text, scope.given),
        .id = checker.newId(),
        .declared = declaration,
        .scope = scope,
    });
    made.type = try checker.types.of(@unionInit(Type.Is, @tagName(tag), made));
    try list.append(checker.arena, made);
    return made.type;
}

/// `Ring<u8, 64>`
fn nameWithGiven(checker: *Checker, name: []const u8, given: []const program.Given) Error![]const u8 {
    if (given.len == 0) return name;
    var text: std.ArrayList(u8) = .empty;
    try text.print(checker.arena, "{s}<", .{name});
    for (given, 0..) |each, i| {
        if (i > 0) try text.appendSlice(checker.arena, ", ");
        switch (each.is) {
            .type => |type_| try text.print(checker.arena, "{f}", .{type_}),
            .number => |number| try text.print(checker.arena, "{d}", .{number}),
        }
    }
    try text.append(checker.arena, '>');
    return text.items;
}

/// Gives the types their names, and checks that they are what the declaration asks for.
pub fn fillGiven(checker: *Checker, scope: Scope, inside: Scope, generics: []const tree.Generic, given: []program.Given, span: Span) Error!void {
    if (given.len != generics.len) return checker.fail(scope, span, "wanted {d} types in < >, found {d}", .{ generics.len, given.len });
    for (generics, given) |generic, *each| each.name = generic.name.text;

    for (generics, given) |generic, each| {
        const wanted = if (generic.type) |written| try names.typeOf(checker, inside, written) else null;
        const wants_number = wanted != null and wanted.?.is == .number;
        switch (each.is) {
            .number => if (!wants_number) return checker.fail(scope, span, "{s} is a type, not a number", .{each.name}),
            .type => |type_| {
                if (wants_number) return checker.fail(scope, span, "{s} is a number, not a type", .{each.name});
                const promised = wanted orelse continue;
                if (promised.is != .interface) return checker.fail(scope, span, "{f} is no interface", .{promised});
                if (!try interfaces.follows(checker, type_, promised.is.interface)) return notFollowed(checker, scope, type_, promised, span);
            },
        }
    }
}

fn notFollowed(checker: *Checker, scope: Scope, type_: *const Type, promised: *const Type, span: Span) Error {
    if (interfaces.ruled(checker, promised.is.interface) == .Ordered) return checker.fail(scope, span, "{f} has no order", .{type_});
    if (interfaces.ruled(checker, promised.is.interface) == .Data) {
        const obstacle = (try data.obstacleIn(checker, type_)).?;
        if (obstacle.where.len > 0) return checker.fail(scope, span, "{f} is no {f}, because its {s} is a {f}", .{ type_, promised, obstacle.where, obstacle.type });
    }
    return checker.fail(scope, span, "{f} is no {f}", .{ type_, promised });
}

pub fn readyStruct(checker: *Checker, structure: *program.Struct) Error!void {
    if (!try begin(&structure.progress)) return;
    errdefer structure.progress = .broken;
    const scope = structure.scope;
    try needDifferentNames(checker, scope, structure.declared.members);

    const fields = try ownFields(checker, scope, structure.declared.members);
    structure.follows = try followedBy(checker, scope, structure.declared.follows);
    structure.fields = fields;
    deepen(fields, structure.type);
    structure.progress = .ready;
    if (try needsAnother(checker, structure.type)) return failEndless(checker, scope, structure.declared.name);
}

fn failEndless(checker: *Checker, scope: Scope, name: tree.Name) Error {
    return checker.fail(scope, name.span, "every {s} would need another one inside, without an end. Say where that may be missing, with ? or in a list", .{name.text});
}

/// What takes up space, and is not worked out.
pub fn ownFields(checker: *Checker, scope: Scope, list: []const tree.Member) Error![]program.Field {
    const written = try writtenFields(checker, list);
    const fields = try checker.arena.alloc(program.Field, written.len);
    for (fields, written) |*to, *field| to.* = try fieldOf(checker, scope, field);
    return fields;
}

/// Those that are kept, and so have to be given.
pub fn writtenFields(checker: *Checker, list: []const tree.Member) Error![]const tree.Field {
    var fields: std.ArrayList(tree.Field) = .empty;
    for (list) |member| {
        const is_kept = member == .field and member.field.worked_out == null and !member.field.native;
        if (is_kept) try fields.append(checker.arena, member.field);
    }
    return fields.items;
}

fn needDifferentNames(checker: *Checker, scope: Scope, list: []const tree.Member) Error!void {
    for (list, 0..) |member, i| {
        const name = nameOf(member) orelse continue;
        for (list[0..i]) |earlier| {
            const other = nameOf(earlier) orelse continue;
            if (std.mem.eql(u8, name.text, other.text)) return checker.failTaken(scope, name.text, name.span, other.span);
        }
    }
}

/// The size of whoever has these would include itself.
fn deepen(fields: []program.Field, owner: *const Type) void {
    for (fields) |*field| field.deep = field.type == owner or holds(field.type, owner);
}

/// Directly, so that its size would include the other. Lists and maps keep theirs elsewhere.
fn holds(outer: *const Type, wanted: *const Type) bool {
    return switch (outer.is) {
        .structure => |structure| anyHolds(structure.fields, wanted),
        .enumeration => |enumeration| for (enumeration.cases) |case| {
            if (anyHolds(case.carries, wanted)) break true;
        } else false,
        .tuple => |parts| anyHolds(parts, wanted),
        .array => |array| array.of == wanted or holds(array.of, wanted),
        .maybe => |inside| inside == wanted or holds(inside, wanted),
        else => false,
    };
}

fn anyHolds(parts: anytype, wanted: *const Type) bool {
    for (parts) |part| if (!isDeep(part) and (part.type == wanted or holds(part.type, wanted))) return true;
    return false;
}

/// The parts of a tuple never are.
fn isDeep(part: anytype) bool {
    return @hasField(@TypeOf(part), "deep") and part.deep;
}

/// Nobody could ever make the first one.
fn needsAnother(checker: *Checker, type_: *const Type) Error!bool {
    var needing: Needing = .{ .arena = checker.arena, .wanted = type_ };
    return needing.inside(type_);
}

const Needing = struct {
    arena: std.mem.Allocator,
    wanted: *const Type,
    /// Those that go in a circle of their own say so themselves.
    seen: std.ArrayList(*const Type) = .empty,

    fn at(self: *Needing, type_: *const Type) Error!bool {
        return type_ == self.wanted or try self.inside(type_);
    }

    fn inside(self: *Needing, type_: *const Type) Error!bool {
        if (std.mem.indexOfScalar(*const Type, self.seen.items, type_) != null) return false;
        try self.seen.append(self.arena, type_);
        return switch (type_.is) {
            .structure => |structure| self.any(structure.fields),
            .enumeration => |enumeration| for (enumeration.cases) |case| {
                if (!try self.any(case.carries)) break false;
            } else enumeration.cases.len > 0,
            .tuple => |parts| self.any(parts),
            .array => |array| array.size > 0 and try self.at(array.of),
            else => false,
        };
    }

    fn any(self: *Needing, parts: anytype) Error!bool {
        for (parts) |part| if (try self.at(part.type)) return true;
        return false;
    }
};

/// Something in here that may be of any length, and is kept elsewhere.
pub fn partWithoutSize(checker: *Checker, type_: *const Type) Error!?*const Type {
    return switch (type_.is) {
        .text, .list, .map, .function, .interface => type_,
        .maybe => |inside| partWithoutSize(checker, inside),
        .array => |array| partWithoutSize(checker, array.of),
        .tuple => |parts| anyWithoutSize(checker, parts),
        .structure => |structure| blk: {
            try readyStruct(checker, structure);
            break :blk anyWithoutSize(checker, structure.fields);
        },
        .enumeration => |enumeration| blk: {
            try readyEnum(checker, enumeration);
            for (enumeration.cases) |case| if (try anyWithoutSize(checker, case.carries)) |found| break :blk found;
            break :blk null;
        },
        else => null,
    };
}

fn anyWithoutSize(checker: *Checker, parts: anytype) Error!?*const Type {
    for (parts) |part| {
        if (isDeep(part)) return part.type;
        if (try partWithoutSize(checker, part.type)) |found| return found;
    }
    return null;
}

/// Whether there is something to do.
pub fn begin(progress: *program.Progress) Error!bool {
    switch (progress.*) {
        .broken => return error.Mistake,
        .started, .ready => return false,
        .untouched => {
            progress.* = .started;
            return true;
        },
    }
}

fn fieldOf(checker: *Checker, scope: Scope, field: *const tree.Field) Error!program.Field {
    const written = if (field.type) |type_| try names.typeOf(checker, scope, type_) else null;
    const default = if (field.value) |value| try constants.inScope(checker, scope, value, written) else null;
    const type_ = written orelse default.?.type;
    if (thingKept(type_)) |thing| return checker.fail(scope, field.name.span, "the {f} may be gone by then, so write {f}?", .{ thing, thing });
    return .{
        .name = field.name.text,
        .type = type_,
        .default = default,
        .public = field.public,
        .open = field.open,
        .using = try isUsed(checker, scope, field, type_),
        .unnamed = field.unnamed,
    };
}

/// `using body = Walker()`
pub fn isUsed(checker: *Checker, scope: Scope, field: *const tree.Field, type_: *const Type) Error!bool {
    const has_members = type_.is == .structure or type_.is == .thing;
    if (field.using and !has_members) return checker.fail(scope, field.name.span, "only what is in a struct can be used like this, not {f}", .{type_});
    return field.using;
}

/// A thing that a value of this type would keep as if it were always there.
fn thingKept(type_: *const Type) ?*const Type {
    return switch (type_.is) {
        .thing, .kind => type_,
        .maybe => |inside| if (inside.isThing()) null else thingKept(inside),
        .list => |item| thingKept(item),
        .array => |array| thingKept(array.of),
        .map => |map| thingKept(map.from) orelse thingKept(map.to),
        .tuple => |parts| for (parts) |part| {
            if (thingKept(part.type)) |thing| break thing;
        } else null,
        else => null,
    };
}

fn followedBy(checker: *Checker, scope: Scope, written: []const *const tree.Type) Error![]const *program.Interface {
    const found = try checker.arena.alloc(*program.Interface, written.len);
    for (written, found) |each, *to| {
        const type_ = try names.typeOf(checker, scope, each);
        if (type_.is != .interface) return checker.fail(scope, each.span, "{f} is no interface", .{type_});
        to.* = type_.is.interface;
    }
    return found;
}

pub fn readyEnum(checker: *Checker, enumeration: *program.Enum) Error!void {
    if (!try begin(&enumeration.progress)) return;
    errdefer enumeration.progress = .broken;
    const scope = enumeration.scope;
    const declared = enumeration.declared;

    enumeration.has = try fieldsOf(checker, scope, declared.has);
    const cases = try checker.arena.alloc(program.Enum.Case, declared.cases.len);
    const carried = try checker.arena.alloc([]program.Field, declared.cases.len);
    for (declared.cases, cases, carried) |case, *to, *carries| {
        carries.* = try fieldsOf(checker, scope, case.carries);
        to.* = .{ .name = case.name.text, .carries = carries.* };
        if (case.values.len != enumeration.has.len) {
            return checker.fail(scope, case.name.span, "every case has {d} values, and this one {d}", .{ enumeration.has.len, case.values.len });
        }
        const values = try checker.arena.alloc(*const @import("code.zig").Expr, case.values.len);
        for (case.values, enumeration.has, values) |value, field, *known| {
            known.* = try constants.inScope(checker, scope, value.value, field.type);
        }
        to.values = values;
    }
    enumeration.follows = try followedBy(checker, scope, declared.follows);
    enumeration.cases = cases;
    for (carried) |fields| deepen(fields, enumeration.type);
    enumeration.progress = .ready;
    try needDifferentCases(checker, enumeration);
    if (try needsAnother(checker, enumeration.type)) return failEndless(checker, scope, declared.name);
}

fn needDifferentCases(checker: *Checker, enumeration: *program.Enum) Error!void {
    const declared = enumeration.declared;
    try needDifferentNames(checker, enumeration.scope, declared.members);
    for (declared.cases, 0..) |case, i| {
        const first = enumeration.caseIndex(case.name.text).?;
        if (first != i) return checker.failTaken(enumeration.scope, case.name.text, case.name.span, declared.cases[first].name.span);
    }
}

pub fn fieldsOf(checker: *Checker, scope: Scope, written: []const tree.Field) Error![]program.Field {
    const fields = try checker.arena.alloc(program.Field, written.len);
    for (written, fields) |*field, *to| {
        to.* = try fieldOf(checker, scope, field);
        to.public = true;
    }
    return fields;
}
