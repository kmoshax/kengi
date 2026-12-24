//! What may change. Whether a function changes the value it is called on shows in its body,
//! so this is only decided when all bodies are known.
const std = @import("std");
const program = @import("program.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Function = program.Function;
const Local = program.Local;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;

/// Somebody changes a place, or calls a function on it that may do so.
pub const Needed = struct {
    place: *const Expr,
    /// Missing when the place is changed for sure.
    called: ?*const Function,
    by: ?*Function,
    scope: Scope,
    span: Span,

    fn happens(self: Needed) bool {
        return if (self.called) |function| function.changes_self else true;
    }
};

pub fn need(body: *Body, place: *const Expr, called: ?*const Function, span: Span) Error!void {
    try body.checker.changes.append(body.checker.arena, .{
        .place = place,
        .called = called,
        .by = body.function,
        .scope = body.scope,
        .span = span,
    });
}

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    findThoseThatChangeSelf(checker);
    for (checker.changes.items) |needed| if (needed.happens()) try checkPlace(checker, needed);
    for (checker.program.interfaces.items) |interface| try checkAnswers(checker, interface);
}

/// Goes on until nobody new is found, because functions call each other.
fn findThoseThatChangeSelf(checker: *Checker) void {
    var found_more = true;
    while (found_more) {
        found_more = false;
        for (checker.changes.items) |needed| {
            const by = needed.by orelse continue;
            const local = rootOf(needed.place) orelse continue;
            const is_new = local == by.self and needed.happens() and !by.changes_self;
            if (!is_new) continue;
            by.changes_self = true;
            found_more = true;
        }
    }
}

/// The variable that a place is in.
fn rootOf(place: *const Expr) ?*const Local {
    return switch (place.is) {
        .local => |local| local,
        .field => |field| rootOf(field.of),
        .item => |item| rootOf(item.of),
        .entry => |entry| rootOf(entry.of),
        .some => |some| rootOf(some.of),
        else => null,
    };
}

fn checkPlace(checker: *Checker, needed: Needed) error{OutOfMemory}!void {
    const mistakes = checker.mistakes;
    const source = needed.scope.file.source;
    if (closedField(needed.scope, needed.place)) |name| {
        return mistakes.add(source, needed.span, "{s} can only be changed by its own module", .{name});
    }
    const local = rootOf(needed.place) orelse return mistakes.add(source, needed.span, "this has no place where a change would stay", .{});
    if (local.can_change or local.lent) return;
    try mistakes.add(source, needed.span, "{s} cannot change. Make it with var, or receive it as &", .{local.name});
}

fn closedField(scope: Scope, place: *const Expr) ?[]const u8 {
    switch (place.is) {
        .field => |field| {
            if (field.of.type.is == .structure) {
                const structure = field.of.type.is.structure;
                const found = structure.fields[field.index];
                if (structure.scope.module != scope.module and !found.open) return found.name;
            }
            return closedField(scope, field.of);
        },
        .item => |item| return closedField(scope, item.of),
        .entry => |entry| return closedField(scope, entry.of),
        .some => |some| return closedField(scope, some.of),
        else => return null,
    }
}

fn checkAnswers(checker: *Checker, interface: *const program.Interface) error{OutOfMemory}!void {
    for (interface.answers.items) |answer| for (answer.parts) |part| {
        if (part != .function or !part.function.changes_self) continue;
        const function = part.function;
        const span = switch (function.declared) {
            inline else => |declared| declared.name.span,
        };
        try checker.mistakes.add(function.scope.file.source, span, "{s} promises {s}, and no promise may change its value", .{ interface.name, function.name });
    };
}
