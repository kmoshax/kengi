//! Once a thing has changed its state, what the old one held is gone.
const std = @import("std");
const changes = @import("changes.zig");
const code = @import("code.zig");
const inside = @import("inside.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Expr = code.Expr;

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    for (checker.program.functions.items) |function| {
        if (function.scope.state == null or !function.changes_state) continue;
        var walk: Walk = .{ .checker = checker, .function = function };
        try walk.block(function.body orelse continue);
    }
}

/// Goes through a function in the order in which it runs.
const Walk = struct {
    checker: *Checker,
    function: *const program.Function,
    has_ended: bool = false,
    /// It ends on one of the ways through the statement that is being looked at.
    may_end: bool = false,
    /// It ended before a `break` or a `continue`.
    left_loop: bool = false,

    pub fn block(self: *Walk, list: code.Block) error{OutOfMemory}!void {
        const before = self.has_ended;
        for (list.statements) |each| try self.statement(each);
        if (list.value) |given| {
            try self.value(given);
            self.has_ended = self.has_ended or self.may_end;
        }
        if (self.has_ended and !list.leaves) self.may_end = true;
        self.has_ended = before;
    }

    fn statement(self: *Walk, each: code.Statement) error{OutOfMemory}!void {
        const outside = self.may_end;
        defer self.may_end = outside;
        self.may_end = false;

        switch (each) {
            .repeat, .count, .each => try self.loop(each),
            .leave => |leave| {
                try inside.ofStatement(each, self);
                const goes_on = leave == .@"break" or leave == .@"continue";
                if (goes_on and self.has_ended) self.left_loop = true;
            },
            .change => |change| {
                try inside.ofStatement(each, self);
                for (change.to) |place| if (changes.isState(place)) {
                    self.may_end = true;
                };
            },
            else => try inside.ofStatement(each, self),
        }
        self.has_ended = self.has_ended or self.may_end;
    }

    /// What ends in one round has ended in the next.
    fn loop(self: *Walk, each: code.Statement) error{OutOfMemory}!void {
        const outside = self.left_loop;
        defer self.left_loop = outside;
        self.left_loop = false;

        try inside.ofStatement(each, self);
        self.may_end = self.may_end or self.left_loop;
        if (!self.may_end) return;

        const before = self.has_ended;
        self.has_ended = true;
        try inside.ofStatement(each, self);
        self.has_ended = before;
    }

    pub fn value(self: *Walk, given: *const Expr) error{OutOfMemory}!void {
        try inside.ofValue(given, self);
        switch (given.is) {
            .inside_state => |state| if (self.has_ended) {
                const name = state.of.type.is.enumeration.cases[state.index].name;
                try self.checker.mistakes.add(self.function.scope.file.source, state.span, "the state has changed before this, so nothing of {s} is left", .{name});
            },
            .call => |call| {
                const is_own = call.self != null and call.self.?.is == .local and call.self.?.is.local == self.function.self;
                if (is_own and call.function.changes_state) self.may_end = true;
            },
            else => {},
        }
    }
};
