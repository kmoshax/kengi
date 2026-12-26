//! Where the checker is inside a function: what has a name there, and what must be given.
const std = @import("std");
const tree = @import("../tree.zig");
const hiding = @import("hiding.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Local = program.Local;
const Scope = program.Scope;
const Failing = @import("failing.zig").Failing;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub const Body = struct {
    checker: *Checker,
    scope: Scope,
    /// Missing for constants.
    function: ?*program.Function = null,
    locals: std.ArrayList(*Local) = .empty,
    /// Names that a line should have made, but there is a mistake in it.
    unknown: std.ArrayList([]const u8) = .empty,
    /// What the function receives with `using`, also without a name.
    used: std.ArrayList(*Local) = .empty,
    /// What `return` gives, also `T!`. Nothing while that is still to be found out.
    gives: ?*const Type = null,
    /// While that is to be found out: what would be good.
    helps: ?*const Type = null,
    /// Whether the value that is looked at now has to become what is wanted. Otherwise that only helps to understand it: `2` next to
    /// a `float` is one as well, and a text next to it stays a text.
    insists: bool = false,
    loops: usize = 0,
    /// Set after a `try`, which hands on whatever fails. It is told when something may.
    tries: ?*bool = null,
    /// Set in a function that is only lent. What fails there goes to whoever called the one that it was lent to.
    failing: ?*Failing = null,
    /// What cannot leave the function, in words, while inside of it.
    stays: ?[]const u8 = null,
    inner: ?*Inner = null,
    /// The number of the `wait` that stands before this.
    waited: ?usize = null,
    /// What is being looked at begins here.
    at: u32 = 0,

    /// A function written inside another one.
    pub const Inner = struct {
        first_local: usize,
        uses: std.ArrayList(*Local) = .empty,
        /// It looks at what is around it, and has no copies.
        is_lent: bool,
        outside: ?*Inner,

        /// How many functions it is inside of.
        pub fn depth(self: *const Inner) usize {
            return if (self.outside) |outside| outside.depth() + 1 else 0;
        }
    };

    pub fn fail(self: *const Body, span: Span, comptime what: []const u8, args: anytype) Error {
        return self.checker.fail(self.scope, span, what, args);
    }

    pub fn expr(self: *const Body, type_: *const Type, is: Expr.Is) Error!*const Expr {
        return self.checker.new(Expr{ .type = type_, .is = is, .at = .{ .source = self.scope.file.source, .place = self.at } });
    }

    pub fn plain(self: *const Body, is: Type.Is) Error!*const Type {
        return self.checker.types.of(is);
    }

    /// What `return` is followed by.
    pub fn valueWanted(self: *const Body) ?*const Type {
        const gives = self.gives orelse return null;
        return if (gives.is == .fails) gives.is.fails.value else gives;
    }

    /// Nothing may hide another name of the same file.
    /// `_` says that nobody needs it, so it gets no name.
    pub fn declare(self: *Body, name: tree.Name, type_: *const Type, can_change: bool) Error!*Local {
        const local = try self.checker.new(Local{
            .name = if (name.isNobody()) "" else name.text,
            .id = self.checker.newId(),
            .type = type_,
            .span = name.span,
            .can_change = can_change,
        });
        if (!name.isNobody()) try self.addLocal(local);
        return local;
    }

    pub fn addLocal(self: *Body, local: *Local) Error!void {
        const other: ?*const Local = self.known(local.name) orelse self.around(local.name);
        if (other) |taken| return self.checker.failTaken(self.scope, local.name, local.span, taken.span);
        try hiding.declare(self.checker, self.scope, local);
        try self.locals.append(self.checker.arena, local);
    }

    fn around(self: *const Body, name: []const u8) ?*const Local {
        const function = self.function orelse return null;
        const outside = function.around orelse return null;
        for (outside.names) |each| if (std.mem.eql(u8, each.name, name)) return each;
        return null;
    }

    fn find(self: *const Body, name: []const u8) ?usize {
        for (self.locals.items, 0..) |local, i| if (std.mem.eql(u8, local.name, name)) return i;
        return null;
    }

    pub fn known(self: *const Body, name: []const u8) ?*Local {
        return self.locals.items[self.find(name) orelse return null];
    }

    /// Inner functions remember what they use from outside.
    pub fn use(self: *Body, name: []const u8) Error!?*Local {
        try self.needKnown(name);
        const index = self.find(name) orelse return null;
        const local = self.locals.items[index];
        if (local.function == null) try self.remember(local, index);
        return local;
    }

    /// Why it is not known was said where it should have been made.
    pub fn needKnown(self: *const Body, name: []const u8) Error!void {
        for (self.unknown.items) |each| if (std.mem.eql(u8, each, name)) return error.Mistake;
    }

    /// Whatever a line with a mistake did is undone, and the next one can be looked at.
    pub fn goOn(self: *Body, before: Body, made: []const tree.Name) error{OutOfMemory}!void {
        const locals = self.locals;
        const unknown = self.unknown;
        self.* = before;
        self.locals = locals;
        self.leave(before.locals.items.len);
        self.unknown = unknown;
        for (made) |name| try self.unknown.append(self.checker.arena, name.text);
    }

    pub fn useSelf(self: *Body) Error!?*Local {
        const function = self.function orelse return null;
        const self_ = function.self orelse return null;
        try self.remember(self_, 0);
        return self_;
    }

    /// Something from outside of all inner functions.
    pub fn useReceived(self: *Body, local: *Local) Error!void {
        return self.remember(local, 0);
    }

    fn remember(self: *Body, local: *Local, index: usize) Error!void {
        const is_self = self.function != null and self.function.?.self == local;
        var inner = self.inner;
        while (inner) |each| : (inner = each.outside) {
            const is_outside = is_self or index < each.first_local;
            const is_new = std.mem.indexOfScalar(*Local, each.uses.items, local) == null;
            if (is_outside and is_new) try each.uses.append(self.checker.arena, local);
        }
    }

    /// Whether something in here only has a copy of it.
    pub fn isCopied(self: *const Body, local: *const Local) bool {
        var inner = self.inner;
        while (inner) |each| : (inner = each.outside) {
            if (!each.is_lent and std.mem.indexOfScalar(*const Local, each.uses.items, local) != null) return true;
        }
        return false;
    }

    /// Whether this runs whenever somebody else likes.
    pub fn isKept(self: *const Body) bool {
        var inner = self.inner;
        while (inner) |each| : (inner = each.outside) if (!each.is_lent) return true;
        return false;
    }

    pub fn mark(self: *const Body) usize {
        return self.locals.items.len;
    }

    /// The names since `mark` end here.
    pub fn leave(self: *Body, to: usize) void {
        self.locals.shrinkRetainingCapacity(to);
    }
};
