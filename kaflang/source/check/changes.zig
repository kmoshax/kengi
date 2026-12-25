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
    /// The same number for everything that one call lends.
    call: usize,
    /// Missing when the place is changed for sure.
    called: ?*const Function,
    /// The place belongs to the function around this one, which gave away a copy.
    outside: bool,
    by: ?*Function,
    scope: Scope,
    span: Span,

    fn happens(self: Needed) bool {
        return if (self.called) |function| function.changes_self else true;
    }
};

pub fn need(body: *Body, place: *const Expr, call: usize, called: ?*const Function, span: Span) Error!void {
    try body.checker.changes.append(body.checker.arena, .{
        .place = place,
        .call = call,
        .called = called,
        .outside = isOutside(body, place),
        .by = body.function,
        .scope = body.scope,
        .span = span,
    });
}

fn isOutside(body: *const Body, place: *const Expr) bool {
    const inner = body.inner orelse return false;
    const local = rootOf(place) orelse return false;
    return std.mem.indexOfScalar(*const Local, inner.uses.items, local) != null;
}

/// Something has a name of its own while the place that it is in may change.
pub const Watched = struct { place: *const Expr, locals: []const *Local, scope: Scope, from: usize, to: usize };

const Watch = struct {
    from: usize,

    pub fn end(self: Watch, body: *Body, place: *const Expr, locals: []const *Local) Error!void {
        const kept = try body.checker.arena.dupe(*Local, locals);
        for (kept) |local| local.part_of = place;
        try body.checker.watched.append(body.checker.arena, .{
            .place = place,
            .locals = kept,
            .scope = body.scope,
            .from = self.from,
            .to = body.checker.changes.items.len,
        });
    }
};

pub fn watch(body: *const Body) Watch {
    return .{ .from = body.checker.changes.items.len };
}

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    findThoseThatChangeSelf(checker);
    for (checker.watched.items) |watched| try checkWatched(checker, watched);
    for (checker.changes.items, 0..) |needed, i| if (needed.happens()) {
        try checkPlace(checker, needed);
        try checkLentOnce(checker, checker.changes.items[0..i], needed);
    };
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
            const is_new = local == by.self and !needed.outside and needed.happens() and !by.changes_self;
            if (!is_new) continue;
            by.changes_self = true;
            found_more = true;
        }
    }
}

fn checkWatched(checker: *Checker, watched: Watched) error{OutOfMemory}!void {
    const root = rootOf(watched.place) orelse return;
    for (checker.changes.items[watched.from..watched.to]) |needed| {
        if (!needed.happens() or rootOf(needed.place) != root) continue;
        for (watched.locals) |local| {
            local.disturbed = true;
            if (local.lent) try checker.mistakes.add(watched.scope.file.source, needed.span, "{s} is a part of this, so it cannot change now", .{local.name});
        }
        return;
    }
}

/// The variable that a place is in.
pub fn rootOf(place: *const Expr) ?*const Local {
    if (place.is == .local) return place.is.local;
    return rootOf(outer(place) orelse return null);
}

fn checkPlace(checker: *Checker, needed: Needed) error{OutOfMemory}!void {
    const mistakes = checker.mistakes;
    const source = needed.scope.file.source;
    if (closedField(needed.scope, needed.place)) |name| {
        return mistakes.add(source, needed.span, "{s} can only be changed by its own module", .{name});
    }
    const local = rootOf(needed.place) orelse return mistakes.add(source, needed.span, "this has no place where a change would stay", .{});
    if (needed.outside) return mistakes.add(source, needed.span, "{s} belongs to the outside, and in here is only a copy of it", .{local.name});
    if (local.can_change or local.lent) return;
    try mistakes.add(source, needed.span, "{s} cannot change. Make it with var, or receive it as &", .{local.name});
}

/// Two that change the same place at once would not see what the other does.
fn checkLentOnce(checker: *Checker, earlier: []const Needed, needed: Needed) error{OutOfMemory}!void {
    var i = earlier.len;
    while (i > 0) : (i -= 1) {
        const other = earlier[i - 1];
        // What stands inside of a call is found after the call has begun.
        if (other.call < needed.call) return;
        const is_twice = other.call == needed.call and other.happens() and overlap(other.place, needed.place);
        if (!is_twice) continue;
        const name = rootOf(needed.place).?.name;
        return checker.mistakes.add(needed.scope.file.source, needed.span, "this call changes {s} already, and nothing is lent twice at once", .{name});
    }
}

/// `pair.a` and `pair.b` are apart. `list[i]` and `list[j]` may be the same.
fn overlap(one: *const Expr, other: *const Expr) bool {
    if (rootOf(one) == null or rootOf(one) != rootOf(other)) return false;
    var deeper = one;
    var flatter = other;
    if (depth(deeper) < depth(flatter)) std.mem.swap(*const Expr, &deeper, &flatter);
    while (depth(deeper) > depth(flatter)) deeper = outer(deeper).?;

    while (outer(deeper)) |around| {
        const is_apart = deeper.is == .field and flatter.is == .field and deeper.is.field.index != flatter.is.field.index;
        if (is_apart) return false;
        deeper = around;
        flatter = outer(flatter).?;
    }
    return true;
}

fn depth(place: *const Expr) usize {
    return if (outer(place)) |around| depth(around) + 1 else 0;
}

/// What a part of something is in.
fn outer(place: *const Expr) ?*const Expr {
    return switch (place.is) {
        .field => |field| field.of,
        .item => |item| item.of,
        .entry => |entry| entry.of,
        .some => |some| some.of,
        else => null,
    };
}

fn closedField(scope: Scope, place: *const Expr) ?[]const u8 {
    if (place.is == .field and place.is.field.of.type.is == .structure) {
        const structure = place.is.field.of.type.is.structure;
        const field = structure.fields[place.is.field.index];
        if (structure.scope.module != scope.module and !field.open) return field.name;
    }
    return closedField(scope, outer(place) orelse return null);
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
