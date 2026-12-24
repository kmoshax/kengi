//! What stands after the dot.
const std = @import("std");
const tree = @import("../tree.zig");
const declarations = @import("declarations.zig");
const interfaces = @import("interfaces.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Given = program.Given;
const Scope = program.Scope;
const Type = @import("types.zig").Type;

pub const Found = union(enum) {
    /// Its place in the struct.
    field: usize,
    /// What every case of an enum has.
    case_field: usize,
    /// Its place in the interface.
    promise: usize,
    member: Member,

    pub const Member = struct { declared: program.Function.Declared, scope: Scope, public: bool };
};

pub fn find(checker: *Checker, type_: *const Type, name: []const u8) Error!?Found {
    switch (type_.is) {
        .structure => |structure| {
            try declarations.readyStruct(checker, structure);
            if (structure.fieldIndex(name)) |index| return .{ .field = index };
            return inList(structure.declared.members, structure.scope, name);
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
        else => {
            const structure = try coreStruct(checker, type_) orelse return null;
            return inList(structure.declared.members, structure.scope, name);
        },
    }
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
    return null;
}

/// The core library says what lists, texts and letters can do, in structs of these names.
fn coreStruct(checker: *Checker, type_: *const Type) Error!?*const program.Struct {
    const name: []const u8, const given: []const Given = switch (type_.is) {
        .text => .{ "Text", &.{} },
        .letter => .{ "Letter", &.{} },
        .list => |item| .{ "List", &.{.{ .name = "T", .is = .{ .type = item } }} },
        .array => |array| .{ "Array", &.{
            .{ .name = "T", .is = .{ .type = array.of } },
            .{ .name = "N", .is = .{ .number = array.size } },
        } },
        .map => |map| .{ "Map", &.{
            .{ .name = "K", .is = .{ .type = map.from } },
            .{ .name = "V", .is = .{ .type = map.to } },
        } },
        else => return null,
    };
    const declared = checker.core.names.get(name) orelse return null;
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    const kept = try checker.arena.dupe(Given, given);
    const found = try declarations.typeOfItem(checker, scope, declared, kept, declared.item.name().span);
    return found.?.is.structure;
}
