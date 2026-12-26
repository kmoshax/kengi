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
    /// What it would be, going by the place where the result goes. It never comes before what the values show.
    hoped: []const ?Is,

    fn indexOf(self: *const Search, name: []const u8) ?usize {
        for (self.generics, 0..) |generic, i| if (std.mem.eql(u8, generic.name.text, name)) return i;
        return null;
    }

    /// What is known already, and what is hoped for.
    fn scopeSoFar(self: *const Search) Error!Scope {
        const arena = self.body.checker.arena;
        var given: std.ArrayList(Given) = .empty;
        try given.appendSlice(arena, self.scope.given);
        for (self.generics, self.found, self.hoped) |generic, found, hoped| {
            if (found orelse hoped) |is| try given.append(arena, .{ .name = generic.name.text, .is = is });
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
                const size: Is = if (type_.is.array.cases) |cases| .{ .type = cases } else .{ .number = type_.is.array.size };
                if (self.indexOf(array.size.is.name.text)) |index| self.keep(index, size);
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
                if (function.gives) |gives| try self.compare(gives, givenWell(written, type_.is.function.gives));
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
        return mentions(self.generics, self.found, written);
    }

    /// Nothing while a part of it is neither known nor hoped for.
    fn hopedFor(self: *const Search, written: *const tree.Type) Error!?*const Type {
        const known = try self.body.checker.arena.dupe(?Is, self.found);
        for (known, self.hoped) |*is, hoped| is.* = is.* orelse hoped;
        if (mentions(self.generics, known, written)) return null;
        return try names.typeOf(self.body.checker, try self.scopeSoFar(), written);
    }

    /// What it receives has to be known before anybody can look into it.
    fn isTooEarly(self: *const Search, field: tree.Field, value: *const tree.Expr) bool {
        if (value.is != .function or field.type == null or field.type.?.is != .function) return false;
        return for (field.type.?.is.function.receives) |received| {
            if (self.mentionsUnknown(received)) break true;
        } else false;
    }

    /// Gives the value when it had to be checked for that.
    fn look(self: *Search, field: tree.Field, given: *const tree.Argument) Error!?*const Expr {
        const written = field.type orelse return null;
        if (!self.mentionsUnknown(written)) return null;

        const value = given.value;
        if (given.is_contents and written.is != .function) try contents.needPlace(self.body, null, value.span);
        try contents.needNoSign(self.body, value);
        if (value.is == .function and written.is == .function) return self.lookInside(written, value);
        if (contents.lentBefore(self.body, value)) |local| {
            try self.compare(written, local.type);
            return null;
        }
        const inside = if (value.is == .lend) value.is.lend else value;
        const actual = try values.adapted(self.body, inside, try self.hopedFor(written));
        if (actual.type.is == .nothing) return self.body.fail(inside.span, "this gives nothing", .{});
        if (actual.type.is != .null) try self.compare(written, actual.type);
        return if (value.is == .lend) null else actual;
    }

    /// `by: &fn(T) -> By = item => item` is understood where it is written, and not where the call is.
    fn lookAtDefaults(self: *Search, receives: []const tree.Field, ordered: []const ?*const tree.Argument) Error!void {
        for (receives, ordered) |field, argument| {
            const value = if (argument == null) field.value orelse continue else continue;
            var apart: Body = .{ .checker = self.body.checker, .scope = try self.scopeSoFar() };
            const around = self.body;
            self.body = &apart;
            defer self.body = around;
            _ = try self.look(field, &.{ .name = null, .value = value });
        }
    }

    /// What a function gives shows once it is known what it receives.
    fn lookInside(self: *Search, written: *const tree.Type, value: *const tree.Expr) Error!*const Expr {
        const wanted = written.is.function;
        for (wanted.receives) |received| if (try self.hopedFor(received) == null) {
            return self.body.fail(value.span, "nothing here says what this function receives", .{});
        };
        const scope = try self.scopeSoFar();
        const receives = try self.body.checker.arena.alloc(*const Type, wanted.receives.len);
        for (wanted.receives, receives) |received, *to| to.* = try names.typeOf(self.body.checker, scope, received);

        const function = value.is.function;
        const helps = if (wanted.gives) |gives| try self.hopedFor(gives) else null;
        const found = try values.innerFunction(self.body, .{ .receives = function.receives, .types = receives, .inside = function.body, .gives = null, .helps = helps, .is_lent = written.lent, .span = value.span });
        if (wanted.gives) |gives| try self.compare(gives, givenWell(written, found.type.is.function.gives));
        return found;
    }
};

/// What is lent may also fail, which has nothing to do with what `T` is.
fn givenWell(function: *const tree.Type, gives: *const Type) *const Type {
    const says_nothing = function.lent and function.is.function.gives.?.fails == .never;
    return if (says_nothing and gives.is == .fails) gives.is.fails.value else gives;
}

/// Whether one of the names in it stands for something that is not known.
fn mentions(generics: []const tree.Generic, known: []const ?Is, written: *const tree.Type) bool {
    switch (written.is) {
        .name => |name| {
            if (isUnknown(generics, known, name.text)) return true;
            for (name.of) |of| if (of == .type and mentions(generics, known, of.type)) return true;
            return false;
        },
        .list => |of| return mentions(generics, known, of),
        .array => |array| {
            const is_open = array.size.is == .name and isUnknown(generics, known, array.size.is.name.text);
            return is_open or mentions(generics, known, array.of);
        },
        .map => |map| return mentions(generics, known, map.from) or mentions(generics, known, map.to),
        .tuple => |parts| {
            for (parts) |part| if (mentions(generics, known, part.type)) return true;
            return false;
        },
        .function => |function| {
            for (function.receives) |received| if (mentions(generics, known, received)) return true;
            return function.gives != null and mentions(generics, known, function.gives.?);
        },
    }
}

fn isUnknown(generics: []const tree.Generic, known: []const ?Is, name: []const u8) bool {
    for (generics, known) |generic, is| if (std.mem.eql(u8, generic.name.text, name)) return is == null;
    return false;
}

/// Nothing that the function receives shows what it is.
pub fn isOnlyWanted(function: *const tree.Function, generic: tree.Generic) bool {
    return for (function.receives) |field| {
        if (field.type != null and mentions(&.{generic}, &.{null}, field.type.?)) break false;
    } else true;
}

fn givenOf(type_: *const Type) ?[]const Given {
    return switch (type_.is) {
        inline .structure, .enumeration, .interface => |declared| declared.scope.given,
        else => null,
    };
}

/// What is written about something with types of its own.
pub const Written = struct {
    generics: []const tree.Generic,
    receives: []const tree.Field,
    gives: ?*const tree.Type = null,
};

/// The types of a struct whose values show them.
pub fn givenByValues(body: *Body, scope: Scope, written: Written, ordered: []const ?*const tree.Argument, checked: []?*const Expr, span: Span) Error![]Given {
    return search(body, scope, written, ordered, checked, null, span);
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
    const written: Written = .{ .generics = function.generics, .receives = function.receives, .gives = function.gives };
    const own = try search(body, scope, written, ordered, checked, wanted, span);

    var with = scope;
    with.given = try std.mem.concat(checker.arena, Given, &.{ scope.given, own });
    const only_own = @constCast(with.given[scope.given.len..]);
    try declarations.fillGiven(checker, body.scope, with, function.generics, only_own, span);
    return with;
}

/// Who is asked first. A bare number takes the type of the others, `0` also that of `0.5`. A function comes last while nobody knows yet
/// what it receives.
const Turn = enum { others, decimal, whole, function };

fn turnOf(searching: *const Search, field: tree.Field, value: *const tree.Expr) Turn {
    if (searching.isTooEarly(field, value)) return .function;
    if (!values.isBareNumber(value)) return .others;
    return if (values.isWhole(value)) .whole else .decimal;
}

fn search(
    body: *Body,
    scope: Scope,
    written: Written,
    ordered: []const ?*const tree.Argument,
    checked: []?*const Expr,
    wanted: ?*const Type,
    span: Span,
) Error![]Given {
    const arena = body.checker.arena;
    const none = try arena.alloc(?Is, written.generics.len);
    @memset(none, null);
    const hoped = try arena.dupe(?Is, none);
    var hoping: Search = .{ .body = body, .scope = scope, .generics = written.generics, .found = hoped, .hoped = none };
    if (written.gives != null and wanted != null) try hoping.compare(written.gives.?, wanted.?);

    const found = try arena.dupe(?Is, none);
    var searching: Search = .{ .body = body, .scope = scope, .generics = written.generics, .found = found, .hoped = hoped };
    for (std.enums.values(Turn)) |turn| {
        for (written.receives, ordered, checked) |field, argument, *value| {
            const given = argument orelse continue;
            const is_next = turn == .function or turnOf(&searching, field, given.value) == turn;
            if (is_next and value.* == null) value.* = try searching.look(field, given);
        }
    }
    try searching.lookAtDefaults(written.receives, ordered);

    const own = try arena.alloc(Given, found.len);
    for (written.generics, found, hoped, own) |generic, is, hope, *to| {
        const known = is orelse hope orelse return body.fail(span, "nothing here says what {s} is. Say what is wanted, such as let a: ... =", .{generic.name.text});
        to.* = .{ .name = generic.name.text, .is = known };
    }
    return own;
}
