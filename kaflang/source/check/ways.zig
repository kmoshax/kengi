//! `shop?.best?.count`: the way to something behind what may be missing.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const code = @import("code.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = code.Expr;
const Local = @import("program.zig").Local;
const Member = @FieldType(tree.Expr.Is, "member");

/// What has to be there, and the name under which the rest of the way finds it.
const Step = struct { of: *const Expr, local: *Local, watch: changes.Watch };

pub const Way = struct {
    steps: std.ArrayList(Step) = .empty,

    /// Gives what stands before the last `?.`, where it is.
    pub fn follow(self: *Way, body: *Body, member: Member) Error!*const Expr {
        const is_longer = member.of.is == .member and member.of.is.member.maybe;
        const of = if (is_longer) try self.memberOf(body, member.of.is.member) else try values.beforeDot(body, member.of);
        if (of.type.is != .maybe) {
            return if (is_longer) of else body.fail(member.of.span, "{f} is never missing", .{of.type});
        }

        const local = try values.hidden(body, of.type.is.maybe, member.of.span);
        local.part_of = of;
        try self.steps.append(body.checker.arena, .{ .of = of, .local = local, .watch = changes.watch(body) });
        return body.expr(local.type, .{ .local = local });
    }

    pub fn memberOf(self: *Way, body: *Body, member: Member) Error!*const Expr {
        return values.valueMember(body, try self.follow(body, member), member.name.text, member.name.span);
    }

    /// Missing when anything on the way is.
    pub fn value(self: *const Way, body: *Body, at_end: *const Expr) Error!*const Expr {
        var all = at_end;
        var i = self.steps.items.len;
        while (i > 0) {
            i -= 1;
            const step = self.steps.items[i];
            try step.watch.end(body, step.of, &.{step.local});
            all = try values.whenThere(body, step.of, step.local, all);
        }
        return all;
    }

    /// Nothing is done when anything on the way is missing.
    pub fn statement(self: *const Way, body: *Body, at_end: code.Statement) Error!code.Statement {
        var all = at_end;
        var i = self.steps.items.len;
        while (i > 0) {
            i -= 1;
            const step = self.steps.items[i];
            try step.watch.end(body, step.of, &.{step.local});
            const inside = try body.checker.arena.dupe(code.Statement, &.{all});
            all = .{ .choice = .{
                .condition = .{ .local = step.local, .value = step.of },
                .then = .{ .statements = inside },
                .otherwise = .{ .statements = &.{} },
            } };
        }
        return all;
    }
};
