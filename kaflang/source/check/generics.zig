//! Finds out what `T` is from the values that are given.
const std = @import("std");
const tree = @import("../tree.zig");
const contents = @import("contents.zig");
const declarations = @import("declarations.zig");
const names = @import("names.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Expr = @import("code.zig").Expr;
const Error = @import("checker.zig").Error;
const Given = @import("program.zig").Given;
const Scope = @import("program.zig").Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

const Is = @FieldType(Given, "is");

const Search = struct {
    body: *Body,
    /// Where the function is declared.
    scope: Scope,
    generics: []const tree.Generic,
    found: []?Is,

    fn indexOf(self: *const Search, name: []const u8) ?usize {
        for (self.generics, 0..) |generic, i| if (std.mem.eql(u8, generic.name.text, name)) return i;
        return null;
    }

    /// What is known already.
    fn scopeSoFar(self: *const Search) Error!Scope {
        const arena = self.body.checker.arena;
        var given: std.ArrayList(Given) = .empty;
        try given.appendSlice(arena, self.scope.given);
        for (self.generics, self.found) |generic, found| {
            if (found) |is| try given.append(arena, .{ .name = generic.name.text, .is = is });
        }
        var scope = self.scope;
        scope.given = given.items;
        return scope;
    }

    /// Goes through both at the same time, and keeps what stands where a `T` is.
    fn compare(self: *Search, written: *const tree.Type, actual: *const Type) Error!void {
        const type_ = if (written.maybe) actual.present() else actual;
        switch (written.is) {
            .name => |name| {
                if (self.indexOf(name.text)) |index| return self.keep(index, .{ .type = type_ });
                if (names.vectorWidth(name.text)) |wide| {
                    if (name.of.len == 1 and name.of[0] == .type) return self.compareParts(name.of[0].type, type_, wide);
                    return;
                }
                const given = givenOf(type_) orelse return;
                for (name.of, 0..) |of, i| {
                    if (i == given.len) return;
                    if (of != .type) continue;
                    switch (given[i].is) {
                        .type => |inside| try self.compare(of.type, inside),
                        .number => |number| if (of.type.is == .name) {
                            if (self.indexOf(of.type.is.name.text)) |index| self.keep(index, .{ .number = number });
                        },
                    }
                }
            },
            .list => |of| if (type_.is == .list) try self.compare(of, type_.is.list),
            .array => |array| if (type_.is == .array) {
                try self.compare(array.of, type_.is.array.of);
                if (array.size.is != .name) return;
                if (self.indexOf(array.size.is.name.text)) |index| self.keep(index, .{ .number = type_.is.array.size });
            },
            .map => |map| if (type_.is == .map) {
                try self.compare(map.from, type_.is.map.from);
                try self.compare(map.to, type_.is.map.to);
            },
            .tuple => |parts| if (type_.is == .tuple and type_.is.tuple.len == parts.len) {
                for (parts, type_.is.tuple) |part, inside| try self.compare(part.type, inside.type);
            },
            .function => |function| if (type_.is == .function) {
                if (function.receives.len != type_.is.function.receives.len) return;
                for (function.receives, type_.is.function.receives) |received, inside| try self.compare(received, inside);
                if (function.gives) |gives| try self.compare(gives, type_.is.function.gives);
            },
        }
    }

    /// `vec3<T>` with a vector, or with the three numbers that become one.
    fn compareParts(self: *Search, written: *const tree.Type, actual: *const Type, wide: u8) Error!void {
        switch (actual.is) {
            .number => |number| if (number.wide == wide) try self.compare(written, try self.body.checker.types.number(number.part())),
            .tuple => |parts| {
                if (parts.len != wide) return;
                // It has to hold the others too.
                const widest = for (parts) |part| {
                    if (part.type.is == .number and !part.type.is.number.whole) break part.type;
                } else parts[0].type;
                try self.compare(written, widest);
            },
            else => {},
        }
    }

    fn keep(self: *Search, index: usize, is: Is) void {
        if (self.found[index] == null) self.found[index] = is;
    }

    fn mentionsUnknown(self: *const Search, written: *const tree.Type) bool {
        return switch (written.is) {
            .name => |name| {
                if (self.indexOf(name.text)) |index| return self.found[index] == null;
                for (name.of) |of| if (of == .type and self.mentionsUnknown(of.type)) return true;
                return false;
            },
            .list => |of| self.mentionsUnknown(of),
            .array => |array| {
                const size_index = if (array.size.is == .name) self.indexOf(array.size.is.name.text) else null;
                return self.mentionsUnknown(array.of) or (size_index != null and self.found[size_index.?] == null);
            },
            .map => |map| self.mentionsUnknown(map.from) or self.mentionsUnknown(map.to),
            .tuple => |parts| for (parts) |part| {
                if (self.mentionsUnknown(part.type)) break true;
            } else false,
            .function => |function| {
                for (function.receives) |received| if (self.mentionsUnknown(received)) return true;
                return function.gives != null and self.mentionsUnknown(function.gives.?);
            },
        };
    }

    /// Gives the value when it had to be checked for that.
    fn look(self: *Search, field: tree.Field, given: *const tree.Argument) Error!?*const Expr {
        const written = field.type orelse return null;
        if (!self.mentionsUnknown(written)) return null;

        const value = given.value;
        if (given.is_contents and written.is != .function) try contents.needPlace(self.body, null, value.span);
        try contents.needNoSign(self.body, value);
        if (value.is == .function and written.is == .function) return self.lookInside(written, value);
        const inside = if (value.is == .lend) value.is.lend else value;
        const actual = try values.settled(self.body, inside, null);
        if (actual.type.is != .null) try self.compare(written, actual.type);
        return if (value.is == .lend) null else actual;
    }

    /// What a function gives shows once it is known what it receives.
    fn lookInside(self: *Search, written: *const tree.Type, value: *const tree.Expr) Error!*const Expr {
        const wanted = written.is.function;
        const scope = try self.scopeSoFar();
        const receives = try self.body.checker.arena.alloc(*const Type, wanted.receives.len);
        for (wanted.receives, receives) |received, *to| to.* = try names.typeOf(self.body.checker, scope, received);

        const function = value.is.function;
        const found = try values.innerFunction(self.body, .{ .receives = function.receives, .types = receives, .inside = function.body, .gives = null, .is_lent = written.lent, .span = value.span });
        if (wanted.gives) |gives| try self.compare(gives, found.type.is.function.gives);
        return found;
    }
};

/// Nothing that the function receives shows what it is.
pub fn isOnlyWanted(function: *const tree.Function, generic: tree.Generic) bool {
    var unknown: ?Is = null;
    const searching: Search = .{ .body = undefined, .scope = undefined, .generics = &.{generic}, .found = (&unknown)[0..1] };
    return for (function.receives) |field| {
        if (field.type != null and searching.mentionsUnknown(field.type.?)) break false;
    } else true;
}

fn givenOf(type_: *const Type) ?[]const Given {
    return switch (type_.is) {
        inline .structure, .enumeration, .interface => |declared| declared.scope.given,
        else => null,
    };
}

/// The scope of the function, with everything it is given. Arguments that had to be checked for that are left in `checked`:
/// doing it again would double the work with every call inside of a call.
pub fn scopeWith(
    body: *Body,
    scope: Scope,
    function: *const tree.Function,
    ordered: []const ?*const tree.Argument,
    checked: []?*const Expr,
    wanted: ?*const Type,
    span: Span,
) Error!Scope {
    if (function.generics.len == 0) return scope;

    const checker = body.checker;
    const own = try search(body, scope, function, ordered, checked, wanted, span);

    var with = scope;
    with.given = try std.mem.concat(checker.arena, Given, &.{ scope.given, own });
    const only_own = @constCast(with.given[scope.given.len..]);
    try declarations.fillGiven(checker, body.scope, with, function.generics, only_own, span);
    return with;
}

fn search(
    body: *Body,
    scope: Scope,
    function: *const tree.Function,
    ordered: []const ?*const tree.Argument,
    checked: []?*const Expr,
    wanted: ?*const Type,
    span: Span,
) Error![]Given {
    const arena = body.checker.arena;
    const found = try arena.alloc(?Is, function.generics.len);
    @memset(found, null);
    var searching: Search = .{ .body = body, .scope = scope, .generics = function.generics, .found = found };

    // A bare number takes the type of the others, so it is asked last.
    for ([_]bool{ false, true }) |bare| {
        for (function.receives, ordered, checked) |field, argument, *value| {
            const given = argument orelse continue;
            if (values.isBareNumber(given.value) == bare) value.* = try searching.look(field, given);
        }
    }

    // What the values do not show, the place where the result goes may.
    if (function.gives != null and wanted != null) try searching.compare(function.gives.?, wanted.?);

    const own = try arena.alloc(Given, found.len);
    for (function.generics, found, own) |generic, is, *to| {
        const known = is orelse return body.fail(span, "nothing here says what {s} is. Say what is wanted, such as let a: ... =", .{generic.name.text});
        to.* = .{ .name = generic.name.text, .is = known };
    }
    return own;
}
