//! What names mean, and which types they are.
const std = @import("std");
const tree = @import("../tree.zig");
const close = @import("close.zig");
const constants = @import("constants.zig");
const declarations = @import("declarations.zig");
const hiding = @import("hiding.zig");
const units = @import("units.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Given = @import("program.zig").Given;
const Module = @import("modules.zig").Module;
const Number = @import("number.zig").Number;
const Scope = @import("program.zig").Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub const Found = union(enum) { given: Given, declared: Module.Declared, module: *Module };

/// Own names win over those of libraries.
pub fn find(checker: *Checker, scope: Scope, name: []const u8, span: Span) Error!?Found {
    for (scope.given) |given| if (std.mem.eql(u8, given.name, name)) return .{ .given = given };
    if (scope.module.names.get(name)) |declared| {
        if (declared.item.is != .function) try hiding.use(checker, scope, declared, .read);
        return .{ .declared = declared };
    }
    if (scope.file.short.get(name)) |module| {
        try checker.need(scope.file, module);
        return .{ .module = module };
    }

    var found: ?Module.Declared = null;
    for (scope.file.open.items) |module| {
        const declared = publicName(module, name) orelse continue;
        if (found) |other| {
            return checker.fail(scope, span, "both {s} and {s} have a {s}. Write {s}.{s}", .{ other.module.name, module.name, name, module.shortName(), name });
        }
        found = declared;
        try checker.need(scope.file, module);
    }
    const declared = found orelse publicName(checker.core, name) orelse return null;
    return .{ .declared = declared };
}

/// For a name that nothing has that could be meant: another folder of the same program may have it for itself. That is said, and then it
/// is understood like everything else, so that all of them show at once.
pub fn findHidden(checker: *Checker, scope: Scope, name: []const u8, span: Span) Error!?Found {
    for (scope.file.open.items) |module| {
        const is_same_program = module.root == scope.module.root;
        const declared = if (is_same_program) module.names.get(name) else null;
        if (declared == null) continue;
        try checker.need(scope.file, module);
        try sayHidden(checker, scope, module, name, span);
        return .{ .declared = declared.? };
    }
    return null;
}

pub fn sayHidden(checker: *Checker, scope: Scope, owner: *const Module, name: []const u8, span: Span) Error!void {
    try checker.mistakes.add(scope.file.source, span, "{s} belongs to {s} alone. Only what is pub can be used outside", .{ name, owner.name });
}

/// `files` in `files.Path`
pub fn moduleCalled(checker: *Checker, scope: Scope, name: []const u8) Error!?*Module {
    const module = scope.file.short.get(name) orelse (scope.file.behind.get(name) orelse null) orelse return null;
    try checker.need(scope.file, module);
    return module;
}

/// Written behind what is said about a name, and empty when nothing else is called like that.
pub const Hidden = struct {
    name: []const u8,
    own: *const Module,
    other: *const Module,

    pub fn format(self: Hidden, out: *std.Io.Writer) std.Io.Writer.Error!void {
        try out.print(". This is the {s} from {s}. For the one from {s} write {s}.{s}", .{ self.name, self.own.name, self.other.name, self.other.shortName(), self.name });
    }
};

/// What is imported and has the same name as something that this module makes itself, which comes first.
pub fn hiddenBehind(scope: Scope, name: []const u8) ?Hidden {
    if (!scope.module.names.contains(name)) return null;
    for (scope.file.open.items) |module| {
        if (publicName(module, name) != null) return .{ .name = name, .own = scope.module, .other = module };
    }
    return null;
}

pub fn publicName(module: *Module, name: []const u8) ?Module.Declared {
    const declared = module.names.get(name) orelse return null;
    return if (declared.item.public) declared else null;
}

/// `files.Path` or only `Path`.
pub fn findDotted(checker: *Checker, scope: Scope, text: []const u8, span: Span) Error!?Found {
    const dot = std.mem.indexOfScalar(u8, text, '.') orelse
        return try find(checker, scope, text, span) orelse findHidden(checker, scope, text, span);
    const module = try moduleCalled(checker, scope, text[0..dot]) orelse
        return checker.fail(scope, span, "{s} is not imported here", .{text[0..dot]});
    return .{ .declared = try inModule(checker, scope, module, text[dot + 1 ..], span) };
}

/// `read` in `file.read`
pub fn inModule(checker: *Checker, scope: Scope, module: *Module, name: []const u8, span: Span) Error!Module.Declared {
    if (publicName(module, name)) |declared| return declared;
    if (module.names.get(name)) |declared| {
        try sayHidden(checker, scope, module, name, span);
        return declared;
    }
    return checker.fail(scope, span, "{s} has nothing called {s}{f}", .{ module.name, name, close.inModule(name, module) });
}

/// With `?` and `!`. Whether it is lent is for whoever receives it.
pub fn typeOf(checker: *Checker, scope: Scope, written: *const tree.Type) Error!*const Type {
    const found = try typeOfResult(checker, scope, written);
    if (found.is == .never) return failNever(checker, scope, written.span);
    return found;
}

fn failNever(checker: *Checker, scope: Scope, span: Span) Error {
    return checker.fail(scope, span, "never stands only behind ->, for a function that does not come back", .{});
}

/// Of a function, which may also say that it never comes back.
pub fn typeOfResult(checker: *Checker, scope: Scope, written: *const tree.Type) Error!*const Type {
    const types = &checker.types;
    var found = try plainType(checker, scope, written);
    if (found.holdsNothing() and !scope.isForNothing()) return checker.fail(scope, written.span, "void is what a function gives that gives nothing. Nobody can keep it", .{});
    if (found.is == .never and (written.maybe or written.fails != .never)) return failNever(checker, scope, written.span);
    if (written.maybe) found = try types.maybe(found);

    return switch (written.fails) {
        .never => found,
        .anyhow => types.of(.{ .fails = .{ .value = found, .mistake = null } }),
        .with => |name| types.of(.{ .fails = .{ .value = found, .mistake = try mistakeType(checker, scope, name) } }),
    };
}

fn mistakeType(checker: *Checker, scope: Scope, name: tree.Name) Error!*const Type {
    const found = try findDotted(checker, scope, name.text, name.span) orelse return noType(checker, scope, name.text, name.span);
    if (found == .declared) if (try declarations.typeOfItem(checker, scope, found.declared, &.{}, name.span)) |type_| return type_;
    return noType(checker, scope, name.text, name.span);
}

fn plainType(checker: *Checker, scope: Scope, written: *const tree.Type) Error!*const Type {
    const types = &checker.types;
    return switch (written.is) {
        .name => |name| namedType(checker, scope, name.text, name.of, written.span),
        .list => |of| types.list(try typeOf(checker, scope, of)),
        .array => |array| types.of(.{ .array = try arrayOf(checker, scope, array) }),
        .map => |map| types.of(.{ .map = .{
            .from = try typeOf(checker, scope, map.from),
            .to = try typeOf(checker, scope, map.to),
        } }),
        .tuple => |parts| {
            const found = try checker.arena.alloc(Type.Part, parts.len);
            for (parts, found) |part, *to| {
                to.* = .{ .name = if (part.name) |name| name.text else null, .type = try typeOf(checker, scope, part.type) };
            }
            return types.of(.{ .tuple = found });
        },
        .function => |function| {
            const receives = try checker.arena.alloc(*const Type, function.receives.len);
            for (function.receives, receives) |received, *to| to.* = try typeOf(checker, scope, received);
            const gives = if (function.gives) |gives| try typeOfResult(checker, scope, gives) else try types.of(.nothing);
            return types.of(.{ .function = .{ .receives = receives, .gives = gives } });
        },
    };
}

fn arrayOf(checker: *Checker, scope: Scope, written: @FieldType(tree.Type.Is, "array")) Error!Type.Array {
    const of = try typeOf(checker, scope, written.of);
    const cases = try casesOf(checker, scope, written.size) orelse {
        return .{ .of = of, .size = try constants.count(checker, scope, written.size) };
    };
    return .{ .of = of, .size = cases.is.enumeration.declared.cases.len, .cases = cases };
}

/// `Side` in `[int; Side]`. Nothing for a number, even if it is called `N`.
fn casesOf(checker: *Checker, scope: Scope, written: *const tree.Expr) Error!?*const Type {
    const name = try typeCalled(checker, written) orelse return null;
    for (scope.given) |given| if (given.is == .number and std.mem.eql(u8, given.name, name)) return null;

    const found = try namedType(checker, scope, name, &.{}, written.span);
    if (found.is != .enumeration) return checker.fail(scope, written.span, "wanted a number or an enum, found {f}", .{found});
    for (found.is.enumeration.declared.cases) |case| {
        if (case.carries.len > 0) return checker.fail(scope, written.span, "{s} carries something, so nobody knows how many {f} there are", .{ case.name.text, found });
    }
    return found;
}

/// The name of a type begins with a capital letter: `Side`, `rules.Side`.
fn typeCalled(checker: *Checker, written: *const tree.Expr) Error!?[]const u8 {
    if (written.is == .name) return if (std.ascii.isUpper(written.is.name.text[0])) written.is.name.text else null;
    if (written.is != .member) return null;

    const member = written.is.member;
    const is_type = member.of.is == .name and std.ascii.isUpper(member.name.text[0]);
    return if (is_type) try std.fmt.allocPrint(checker.arena, "{s}.{s}", .{ member.of.is.name.text, member.name.text }) else null;
}

pub fn builtIn(name: []const u8) ?Type.Is {
    const known = std.StaticStringMap(Type.Is).initComptime(.{
        .{ "void", Type.Is.nothing },
        .{ "never", Type.Is.never },
        .{ "bool", Type.Is.boolean },
        .{ "char", Type.Is.letter },
        .{ "string", Type.Is.text },
    });
    if (known.get(name)) |is| return is;
    if (vectorWidth(name)) |wide| return .{ .number = Number.float.sideBySide(wide) };
    return if (Number.called(name)) |number| .{ .number = number } else null;
}

/// `vec3` has 3.
pub fn vectorWidth(name: []const u8) ?u8 {
    const is_vector = name.len == 4 and std.mem.startsWith(u8, name, "vec") and name[3] >= '2' and name[3] <= '4';
    return if (is_vector) name[3] - '0' else null;
}

/// `Range<int>`
fn rangeOf(checker: *Checker, scope: Scope, of: []const tree.Type.Of, span: Span) Error!*const Type {
    if (of.len != 1 or of[0] != .type) return checker.fail(scope, span, "Range takes the type of its ends, as in Range<int>", .{});
    const end = try typeOf(checker, scope, of[0].type);
    const has_order = end.is == .letter or (end.is == .number and end.number().?.wide == 1);
    if (!has_order) return checker.fail(scope, of[0].type.span, "a range goes from one number or letter to another, not over {f}", .{end});
    return checker.types.of(.{ .range = end });
}

/// `vec3<m>`, `vec3<int>`
fn vectorOf(checker: *Checker, scope: Scope, wide: u8, of: []const tree.Type.Of, span: Span) Error!*const Type {
    if (of.len != 1 or of[0] != .type) return checker.fail(scope, span, "vec{d} takes the type of its parts, and nothing else", .{wide});
    const part = try typeOf(checker, scope, of[0].type);
    const number = part.number();
    if (number == null or number.?.wide > 1) return checker.fail(scope, of[0].type.span, "a vec{d} is made of numbers, not of {f}", .{ wide, part });
    return checker.types.number(number.?.sideBySide(wide));
}

fn namedType(checker: *Checker, scope: Scope, name: []const u8, of: []const tree.Type.Of, span: Span) Error!*const Type {
    if (builtIn(name)) |is| {
        if (of.len == 0) return checker.types.of(is);
        if (vectorWidth(name)) |wide| return vectorOf(checker, scope, wide, of, span);
        const has_unit = is == .number and of.len == 1 and of[0] == .type and of[0].type.is == .name;
        if (!has_unit) return checker.fail(scope, span, "{s} takes one unit, and nothing else", .{name});
        const unit = try units.called(checker, scope, of[0].type.is.name.text, of[0].type.span);
        return checker.types.number(is.number.with(unit.unit));
    }

    if (std.mem.eql(u8, name, "Range")) return rangeOf(checker, scope, of, span);

    const is_unit = std.mem.indexOfAny(u8, name, "/*") != null;
    if (!is_unit) if (try findDotted(checker, scope, name, span)) |found| switch (found) {
        .given => |given| if (given.is == .type) return given.is.type,
        .module => {},
        .declared => |declared| {
            const given = try givenTypes(checker, scope, of);
            if (try declarations.typeOfItem(checker, scope, declared, given, span)) |type_| return type_;
        },
    };

    const unit = try units.find(checker, scope, name, span) orelse return noType(checker, scope, name, span);
    return checker.types.number(unit.number());
}

fn noType(checker: *Checker, scope: Scope, name: []const u8, span: Span) Error {
    return checker.fail(scope, span, "there is no type called {s}{f}", .{ name, close.toType(checker, scope, name) });
}

/// What stands in `<u8, 64>`. The names are filled in by whoever knows the declaration.
pub fn givenTypes(checker: *Checker, scope: Scope, of: []const tree.Type.Of) Error![]Given {
    const given = try checker.arena.alloc(Given, of.len);
    for (of, given) |each, *to| to.* = .{ .name = "", .is = switch (each) {
        .number => |number| .{ .number = try constants.whole(checker, scope, number) },
        .type => |written| givenNumber(scope, written) orelse .{ .type = try typeOf(checker, scope, written) },
    } };
    return given;
}

/// `Ring<T, N>` inside something that was itself given `N`.
fn givenNumber(scope: Scope, written: *const tree.Type) ?@FieldType(Given, "is") {
    if (written.is != .name) return null;
    for (scope.given) |given| {
        if (given.is == .number and std.mem.eql(u8, given.name, written.is.name.text)) return given.is;
    }
    return null;
}
