//! What several types can answer, and how each of them does.
const std = @import("std");
const tree = @import("../tree.zig");
const data = @import("data.zig");
const declarations = @import("declarations.zig");
const functions = @import("functions.zig");
const members = @import("members.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Interface = program.Interface;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub fn ready(checker: *Checker, interface: *Interface) Error!void {
    if (!try declarations.begin(&interface.progress)) return;
    errdefer interface.progress = .broken;

    const promises = try checker.arena.alloc(Interface.Promise, interface.declared.members.len);
    for (interface.declared.members, promises) |*member, *promise| promise.* = try promisedBy(checker, interface.scope, member);
    interface.promises = promises;
    interface.progress = .ready;
}

pub fn promisedBy(checker: *Checker, scope: Scope, member: *const tree.Member) Error!Interface.Promise {
    return switch (member.*) {
        .function => |function| promisedFunction(checker, scope, member, function),
        .field => |field| promisedValue(checker, scope, member, field),
        else => unreachable,
    };
}

fn promisedFunction(checker: *Checker, scope: Scope, member: *const tree.Member, function: tree.Function) Error!Interface.Promise {
    const receives = try checker.arena.alloc(*const Type, function.receives.len);
    for (function.receives, receives) |field, *to| {
        const written = field.type orelse return checker.fail(scope, field.name.span, "{s} needs a type here", .{field.name.text});
        to.* = try names.typeOf(checker, scope, written);
    }
    return .{
        .name = function.name.text,
        .is_value = false,
        .receives = receives,
        .gives = if (function.gives) |written| try names.typeOf(checker, scope, written) else try checker.types.of(.nothing),
        .usual = function.body,
        .declared = member,
    };
}

fn promisedValue(checker: *Checker, scope: Scope, member: *const tree.Member, field: tree.Field) Error!Interface.Promise {
    const written = field.type orelse return checker.fail(scope, field.name.span, "{s} needs a type here", .{field.name.text});
    return .{
        .name = field.name.text,
        .is_value = true,
        .receives = &.{},
        .gives = try names.typeOf(checker, scope, written),
        .usual = if (field.worked_out) |value| .{ .value = value } else null,
        .declared = member,
    };
}

/// The interface that every mistake follows.
pub fn anyMistake(checker: *Checker, scope: Scope, span: Span) Error!*const Type {
    const declared = checker.core.names.get("Error") orelse return checker.fail(scope, span, "the core library has no Error", .{});
    return (try declarations.typeOfItem(checker, scope, declared, &.{}, span)).?;
}

/// The core library has only the names of these. Which types follow them shows, so nobody says it.
const Ruled = enum { Number, Ordered, Data };

/// Which of them it is.
pub fn ruled(checker: *const Checker, interface: *const Interface) ?Ruled {
    return if (interface.scope.module == checker.core) std.meta.stringToEnum(Ruled, interface.name) else null;
}

pub fn follows(checker: *Checker, type_: *const Type, interface: *Interface) Error!bool {
    if (ruled(checker, interface)) |rule| return switch (rule) {
        .Number => type_.is == .number,
        .Ordered => type_.hasOrder(),
        .Data => try data.obstacleIn(checker, type_) == null,
    };
    const followed: []const *Interface = switch (type_.is) {
        .interface => |itself| return itself == interface,
        .structure => |structure| blk: {
            try declarations.readyStruct(checker, structure);
            break :blk structure.follows;
        },
        .enumeration => |enumeration| blk: {
            try declarations.readyEnum(checker, enumeration);
            break :blk enumeration.follows;
        },
        else => return false,
    };
    return std.mem.indexOfScalar(*Interface, followed, interface) != null;
}

/// How a type that follows the interface keeps each of its promises.
pub fn answer(checker: *Checker, interface: *Interface, type_: *const Type, scope: Scope, span: Span) Error!usize {
    try ready(checker, interface);
    for (interface.answers.items, 0..) |known, i| if (known.type == type_) return i;

    // It is in the list before its functions are looked at, because they may need it again.
    const index = interface.answers.items.len;
    const parts = try checker.arena.alloc(Interface.Part, interface.promises.len);
    try interface.answers.append(checker.arena, .{ .type = type_, .parts = parts });
    for (interface.promises, parts) |promise, *part| part.* = try keep(checker, promise, interface, type_, scope, span);
    return index;
}

fn keep(checker: *Checker, promise: Interface.Promise, interface: *Interface, type_: *const Type, scope: Scope, span: Span) Error!Interface.Part {
    const found = try members.find(checker, type_, promise.name) orelse {
        if (promise.usual == null) return checker.fail(scope, span, "{f} promises to be {s}, but has no {s}", .{ type_, interface.name, promise.name });
        const declared: program.Function.Declared = switch (promise.declared.*) {
            .function => |*function| .{ .function = function },
            .field => |*field| .{ .value = field },
            else => unreachable,
        };
        return .{ .function = try functions.functionOf(checker, declared, interface.scope, type_) };
    };

    switch (found) {
        .field => |index| {
            const field = type_.is.structure.fields[index];
            if (promise.is_value and field.type == promise.gives) return .{ .field = index };
        },
        .case_field => |index| {
            const field = type_.is.enumeration.has[index];
            if (promise.is_value and field.type == promise.gives) return .{ .case_field = index };
        },
        .member => |member| {
            const function = try functions.functionOf(checker, member.declared, member.scope, type_);
            if (keeps(function, promise)) return .{ .function = function };
        },
        else => {},
    }
    return checker.fail(scope, span, "{f}.{s} is not what {s} promises", .{ type_, promise.name, interface.name });
}

fn keeps(function: *const program.Function, promise: Interface.Promise) bool {
    const is_value = function.declared == .value;
    if (is_value != promise.is_value or function.gives != promise.gives) return false;
    if (function.receives.len != promise.receives.len) return false;
    for (function.receives, promise.receives) |received, wanted| if (received.local.type != wanted) return false;
    return true;
}
