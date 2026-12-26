//! What runs at the same time: the parts of `wait (a(), b())`, and whatever is lent to a function that does so with it. All of them look at
//! the same things around them, so none of them can change these.
const changes = @import("changes.zig");
const Checker = @import("checker.zig").Checker;
const Function = @import("program.zig").Function;
const Local = @import("program.zig").Local;
const Inside = changes.Contents.Inside;

/// Of one `wait (a(), b())`.
pub const Group = struct { by: ?*Function, parts: []const Inside };

/// Goes on until nobody new is found, because what is lent is lent on.
pub fn findWhoRunsAtOnce(checker: *Checker) void {
    for (checker.together.items) |group| if (group.by) |by| {
        var count: usize = 0;
        for (group.parts) |part| if (usesLent(checker, part)) {
            count += 1;
        };
        if (count > 1) by.runs_at_once = true;
    };
    var found_more = true;
    while (found_more) {
        found_more = false;
        for (checker.contents.items) |contents| if (contents.by) |by| {
            const is_new = !by.runs_at_once and runsAtOnce(contents.function) and passesOn(checker, contents);
            if (!is_new) continue;
            by.runs_at_once = true;
            found_more = true;
        };
    }
}

/// Only those that wait are native and do so.
fn runsAtOnce(function: *const Function) bool {
    return function.runs_at_once or (function.native and function.waits);
}

/// Whether it runs something that was lent to the function around the call.
fn passesOn(checker: *const Checker, contents: changes.Contents) bool {
    return usesLent(checker, contents.written_here orelse return true);
}

fn usesLent(checker: *const Checker, inside: Inside) bool {
    return for (inside.changes.of(checker)) |needed| {
        if (needed.is_contents) break true;
    } else false;
}

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    for (checker.together.items) |group| for (group.parts) |part| {
        try check(checker, part, "the others run at the same time", .{});
    };
    for (checker.contents.items) |contents| if (runsAtOnce(contents.function)) {
        try check(checker, contents.written_here orelse continue, "{s} runs this several times at the same time", .{contents.function.name});
    };
}

fn check(checker: *Checker, inside: Inside, comptime why: []const u8, args: anytype) error{OutOfMemory}!void {
    for (inside.changes.of(checker)) |needed| {
        const root = changes.rootOf(needed.place orelse continue) orelse continue;
        if (!needed.happens() or isInside(root, inside.first_id)) continue;
        try checker.mistakes.add(needed.scope.file.source, needed.span, why ++ ", so nothing in here can change {s}", args ++ .{root.name});
    }
}

/// Whether it has its name in there. Everything around it was there before.
fn isInside(local: *const Local, first_id: usize) bool {
    return local.id > first_id;
}
