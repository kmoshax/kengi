//! In one file a name means one thing. What another file of the folder calls `width` may be a `let width` here, as long as this file does
//! not use the other one as well. Brackets tell a function from a value, so `let total = total(goods)` is no such case.
const std = @import("std");
const callable = @import("callable.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Module = @import("modules.zig").Module;
const Scope = @import("program.zig").Scope;
const Local = @import("program.zig").Local;
const tree = @import("../tree.zig");

/// A name from outside of all functions, as one file writes it.
pub const Use = struct { file: *const Module.File, item: *const tree.Item, how: enum { called, read } };

/// What stands inside of a function and has such a name too.
pub const Hiding = struct { local: *const Local, scope: Scope, by: Module.Declared };

pub fn use(checker: *Checker, scope: Scope, declared: Module.Declared, how: @FieldType(Use, "how")) Error!void {
    // A unit only stands behind a number, where nothing else does.
    if (declared.item.is == .unit) return;
    try checker.used_names.put(checker.arena, .{ .file = scope.file, .item = declared.item, .how = how }, {});
}

pub fn declare(checker: *Checker, scope: Scope, local: *const Local) Error!void {
    const declared = scope.module.names.get(local.name) orelse return;
    const is_told_apart = declared.item.is == .function and !isCalled(local);
    if (declared.file == scope.file and !is_told_apart) return checker.failTaken(scope, local.name, local.span, declared.item.name().span);
    try checker.hidings.append(checker.arena, .{ .local = local, .scope = scope, .by = declared });
}

pub fn checkAll(checker: *Checker) Error!void {
    for (checker.hidings.items) |hiding| {
        const is_read = checker.used_names.contains(.{ .file = hiding.scope.file, .item = hiding.by.item, .how = .read });
        const is_called = checker.used_names.contains(.{ .file = hiding.scope.file, .item = hiding.by.item, .how = .called });
        if (!is_read and !(is_called and isCalled(hiding.local))) continue;

        const source = hiding.by.file.source;
        const line, _ = source.lineAndColumn(hiding.by.item.name().span.from);
        try checker.mistakes.add(hiding.scope.file.source, hiding.local.span, "this file also uses the {s} of {s}:{d}, so one of the two needs another name", .{ hiding.local.name, source.path, line });
    }
}

fn isCalled(local: *const Local) bool {
    return local.function != null or callable.isFunction(local.type);
}
