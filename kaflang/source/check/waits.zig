//! Where time passes. A function does not say that it waits, but every call to it does, so everybody sees where others may
//! be at work. Who waits is only known when all bodies are.
const changes = @import("changes.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Function = program.Function;
const Needed = changes.Needed;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;

/// A `wait` that somebody wrote.
pub const Mark = struct { scope: Scope, span: Span, is_needed: bool = false };

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    for (checker.changes.items) |needed| if (needed.place == null) try checkMark(checker, needed);
    for (checker.waits.items) |mark| if (!mark.is_needed) try checker.mistakes.add(mark.scope.file.source, mark.span, "nothing here waits", .{});
    for (checker.together.items) |some| try checkTogether(checker, some);
    for (checker.program.functions.items) |function| if (function.declared == .value) try checkValue(checker, function);
}

fn checkMark(checker: *Checker, needed: Needed) error{OutOfMemory}!void {
    // Nobody knows who answers, what is generic may wait for others, and so may what is broken.
    const is_open = needed.asked != null or needed.scope.given.len > 0 or needed.isUnsure();
    const waits = needed.mayWait();
    if (needed.mark) |mark| if (waits or is_open) {
        checker.waits.items[mark].is_needed = true;
    };
    if (!waits) return;

    if (needed.is_handed) return add(checker, needed, "{s} waits, and whoever calls it would not know. Write a function here that says wait", .{nameOf(needed)});
    const is_call = needed.called != null or needed.asked != null;
    if (is_call and needed.mark == null) return add(checker, needed, "{s} takes time, so write wait before it", .{nameOf(needed)});
    if (needed.is_kept) return add(checker, needed, "somebody keeps this function, and does not expect that it waits. Only what is lent can wait, as in &fn()", .{});
    if (needed.by == null) return add(checker, needed, "this is worked out before anything begins, so it cannot wait", .{});
    if (isSlow(needed)) if (keeperOf(checker)) |kind| {
        return add(checker, needed, "{s} looks after every {s} itself, and gives nobody time to wait for something slow", .{ kind.scope.module.name, kind.declared.name.text });
    };
}

/// It is written in Zig, and lets others work meanwhile.
fn isSlow(needed: Needed) bool {
    return needed.called != null and needed.called.?.native;
}

/// A library that keeps its things in its own way.
fn keeperOf(checker: *const Checker) ?*const program.Kind {
    for (checker.program.kinds.items) |kind| if (kind.declared.native) return kind;
    return null;
}

/// All of them run at the same time.
fn checkTogether(checker: *Checker, some: changes.Some) error{OutOfMemory}!void {
    for (some.of(checker)) |needed| {
        const place = needed.place orelse continue;
        const root = changes.rootOf(place) orelse continue;
        if (needed.happens()) try add(checker, needed, "the others run at the same time, so nothing in here can change {s}", .{root.name});
    }
}

/// `area => width * height` looks like a field.
fn checkValue(checker: *Checker, function: *const Function) error{OutOfMemory}!void {
    const source = function.scope.file.source;
    const span = function.declared.value.name.span;
    if (function.waits) try checker.mistakes.add(source, span, "{s} has no brackets, so nobody would see that it waits. Make it a fn", .{function.name});
    if (function.changes_self) try checker.mistakes.add(source, span, "{s} has no brackets, so nobody would see that it changes something. Make it a fn", .{function.name});
}

fn nameOf(needed: Needed) []const u8 {
    if (needed.called) |function| return function.name;
    const asked = needed.asked orelse return "this";
    return switch (asked.of.is) {
        .interface => |interface| interface.promises[asked.promise].name,
        .kind => |kind| kind.offers[asked.promise].name,
        else => unreachable,
    };
}

fn add(checker: *Checker, needed: Needed, comptime what: []const u8, args: anytype) error{OutOfMemory}!void {
    try checker.mistakes.add(needed.scope.file.source, needed.span, what, args);
}
