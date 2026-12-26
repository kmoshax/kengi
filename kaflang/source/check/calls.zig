//! Everything that is written with brackets behind it.
const std = @import("std");
const tree = @import("../tree.zig");
const arguments = @import("arguments.zig");
const callable = @import("callable.zig");
const changes = @import("changes.zig");
const close = @import("close.zig");
const constants = @import("constants.zig");
const contents = @import("contents.zig");
const declarations = @import("declarations.zig");
const failing = @import("failing.zig");
const functions = @import("functions.zig");
const generics = @import("generics.zig");
const handlers = @import("handlers.zig");
const hiding = @import("hiding.zig");
const members = @import("members.zig");
const names = @import("names.zig");
const nested = @import("nested.zig");
const offers = @import("offers.zig");
const program = @import("program.zig");
const things = @import("things.zig");
const tryFit = @import("fit.zig").tryFit;
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Function = program.Function;
const Module = @import("modules.zig").Module;
const Number = @import("number.zig").Number;
const Place = arguments.Place;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const Way = @import("ways.zig").Way;

const Call = @FieldType(tree.Expr.Is, "call");
const Member = @FieldType(tree.Expr.Is, "member");
const Arguments = []const tree.Argument;
/// One for each place that a call fills.
const Ordered = []const ?*const tree.Argument;

pub fn call(body: *Body, written: Call, wanted: ?*const Type, span: Span) Error!*const Expr {
    const given = try contents.inBrackets(body, written, span);
    return switch (written.of.is) {
        .case => |name| shortCase(body, name, given, wanted, span),
        .name => |name| byName(body, name, given, wanted, written.of.span, span),
        .member => |member| byMember(body, member, given, wanted, span),
        else => onFunctionValue(body, try values.settled(body, written.of, null), given, span),
    };
}

fn byName(body: *Body, written: @FieldType(tree.Expr.Is, "name"), given: Arguments, wanted: ?*const Type, name_span: Span, span: Span) Error!*const Expr {
    const name = written.text;
    try body.needKnown(name);
    if (body.known(name)) |local| {
        if (local.function) |function| return onNested(body, function, given, span);
        if (local.is_only_called) {
            try changes.needContents(body, span);
            return onFunctionValue(body, try contents.onlyCalled(body, local, name_span), given, span);
        }
        if (callable.isFunction(local.type)) return onFunctionValue(body, try values.named(body, name, name_span), given, span);
    }
    if (try values.ofSelf(body, name, .called, name_span)) |found| return onMember(body, found.of, found.member, name, given, wanted, name_span, span);
    if (try values.ofUsed(body, name, .called, name_span)) |found| return onMember(body, found.of, found.member, name, given, wanted, name_span, span);
    if (names.builtIn(name)) |is| return converted(body, is, given, span);
    if (std.meta.stringToEnum(Known, name)) |known| return known.call(body, given, span);

    const found = try names.find(body.checker, body.scope, name, name_span) orelse try ofOtherFolder(body, name, name_span) orelse
        return onFunctionValue(body, try values.named(body, name, name_span), given, span);
    return switch (found) {
        .declared => |declared| onItem(body, declared, written.types, given, wanted, span),
        .given => |each| if (each.is == .type) make(body, each.is.type, given, span) else body.fail(name_span, "{s} is a number", .{name}),
        .module => |module| body.fail(name_span, "{s} is a {s}", .{ name, module.what() }),
    };
}

fn ofOtherFolder(body: *Body, name: []const u8, span: Span) Error!?names.Found {
    return if (try values.isNearer(body, name, span)) null else names.findHidden(body.checker, body.scope, name, span);
}

fn byMember(body: *Body, member: Member, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    const name = member.name.text;
    if (try values.outsideName(body, member.of)) |outside| switch (outside) {
        .type => |type_| return caseOf(body, type_, name, given, span),
        .open => |declared| return caseByValues(body, declared, name, given, wanted, span),
        .module => |module| {
            const declared = try names.inModule(body.checker, body.scope, module, name, member.name.span);
            return onItem(body, declared, member.types, given, wanted, span);
        },
    };

    if (!member.maybe) return onNamedMember(body, try values.beforeDot(body, member.of), member.name, given, wanted, span);

    var way: Way = .{};
    const of = try way.follow(body, member);
    return way.value(body, try onNamedMember(body, of, member.name, given, wanted, span));
}

fn onNamedMember(body: *Body, of: *const Expr, name: tree.Name, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    const found = try values.memberFrom(body, of, name.text) orelse {
        if (of.type.is == .maybe) return body.fail(name.span, "{f} may be missing. Write ?.{s}", .{ of.type, name.text });
        if (of.type.isThing() and body.waited != null) return handlers.answered(body, of, name, given, span);
        return body.fail(name.span, "{f} has no {s}{f}", .{ of.type, name.text, close.toMember(body.checker, name.text, of.type).orElsewhere() });
    };
    return onMember(body, of, found, name.text, given, wanted, name.span, span);
}

fn onMember(body: *Body, of: *const Expr, found: members.Found, name: []const u8, given: Arguments, wanted: ?*const Type, name_span: Span, span: Span) Error!*const Expr {
    switch (found) {
        .member => |member| if (member.declared == .function) {
            try values.needPublic(body, member.scope.module, member.public or members.isOffered(of.type, name), name, name_span);
            return onValue(body, member, of, name_span, given, wanted, span);
        },
        .promise => |index| {
            const promise = of.type.is.interface.promises[index];
            if (!promise.is_value) return ask(body, of, promise, index, given, span);
        },
        .offer => |index| if (!offers.kindOf(of).offers[index].promise.is_value) {
            const any = try offers.asKind(body, of);
            const offer = offers.kindOf(of).offers[index];
            if (!offer.isNative()) return ask(body, any, offer.promise, index, given, span);
            const usual = offer.usual.?;
            const member: members.Found.Member = .{ .declared = usual.declared, .scope = usual.scope, .public = true };
            return onValue(body, member, any, name_span, given, wanted, span);
        },
        .remove => {
            if (given.len > 0) return body.fail(span, "remove receives nothing", .{});
            try changes.needSend(body, span);
            return body.expr(try body.plain(.nothing), .{ .remove = of });
        },
        .through => |way| {
            const inside = try values.whatIsUsed(body, of, way.step.*, name, name_span);
            return onMember(body, inside, way.then.*, name, given, wanted, name_span, span);
        },
        .handler => if (body.waited != null) return handlers.answered(body, of, .{ .text = name, .span = name_span }, given, span),
        .clash, .field, .part, .case_field, .thing_field, .state, .state_field, .setting => {},
    }
    return onFunctionValue(body, try values.ofValue(body, of, found, name, name_span), given, span);
}

/// Through an interface, or a kind.
fn ask(body: *Body, of: *const Expr, promise: program.Interface.Promise, index: usize, given: Arguments, span: Span) Error!*const Expr {
    const receives = promise.declared.function.receives;
    const places = try placesOf(body, receives);
    const ordered = try arguments.order(body, places, given, span);
    try arguments.need(body, places, promise.receives, ordered);

    const found = try body.checker.arena.alloc(*const Expr, places.len);
    for (found, ordered, promise.receives) |*to, argument, type_| {
        const value = argument orelse return body.fail(span, "a promise has no default values yet", .{});
        to.* = try arguments.kept(body, value, type_);
    }
    try changes.needAsk(body, of, index, span);
    return body.expr(promise.gives, .{ .ask = .{ .of = of, .promise = index, .values = found } });
}

/// Calls a function that belongs to the type of `self`.
pub fn onValue(body: *Body, member: members.Found.Member, self: *const Expr, self_span: Span, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    return onDeclared(body, member.declared.function, member.scope, .{ .value = self, .span = self_span }, given, wanted, span);
}

fn onItem(body: *Body, declared: Module.Declared, types: []const tree.Type.Of, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    const name = declared.item.name().text;
    switch (declared.item.is) {
        .function => |*function| {
            try hiding.use(body.checker, body.scope, declared, .called);
            const scope: Scope = .{ .module = declared.module, .file = declared.file };
            return onDeclared(body, function, scope, null, given, wanted, span);
        },
        .structure => |*structure| {
            const is_open = types.len == 0 and structure.generics.len > 0;
            if (is_open) return if (shownType(declared, wanted)) |type_| make(body, type_, given, span) else makeByValues(body, declared, given, span);

            const own = try names.givenTypes(body.checker, body.scope, types);
            const type_ = try declarations.typeOfItem(body.checker, body.scope, declared, own, span);
            return make(body, type_.?, given, span);
        },
        .enumeration => return body.fail(span, "say which one, such as {s}.{s}", .{ name, declared.item.is.enumeration.cases[0].name.text }),
        .thing => return make(body, try things.typeOf(body.checker, declared), given, span),
        .constant => return onFunctionValue(body, (try constants.constantOf(body.checker, declared)).value, given, span),
        .unit => return body.fail(span, "a unit stands behind what it counts, such as (length){s}", .{name}),
        .interface, .kind => {
            const example = if (std.mem.eql(u8, name, "Error")) ", such as Failure" else "";
            return body.fail(span, "{s} is what others answer, so make one of those{s}", .{ name, example });
        },
        else => return body.fail(span, "{s} cannot be called", .{name}),
    }
}

/// `let ring: Ring<u8, 64> = Ring()`
fn shownType(declared: Module.Declared, wanted: ?*const Type) ?*const Type {
    const type_ = (wanted orelse return null).present();
    const is_it = switch (type_.is) {
        .structure => |structure| declared.item.is == .structure and structure.declared == &declared.item.is.structure,
        .enumeration => |enumeration| declared.item.is == .enumeration and enumeration.declared == &declared.item.is.enumeration,
        else => false,
    };
    return if (is_it) type_ else null;
}

/// `Box(3)` is a `Box<int>`, because its values say so.
fn makeByValues(body: *Body, declared: Module.Declared, given: Arguments, span: Span) Error!*const Expr {
    const structure = &declared.item.is.structure;
    if (given.len == 0) return body.fail(span, "say which types it has, such as {s}<int>()", .{structure.name.text});

    const receives = try declarations.writtenFields(body.checker, structure.members);
    const checked = try body.checker.arena.alloc(?*const Expr, receives.len);
    const type_ = try typeByValues(body, declared, .{ .generics = structure.generics, .receives = receives }, given, checked, span);
    return makeWith(body, type_, given, checked, span);
}

/// `Answer.is(3)` is an `Answer<int>`.
pub fn caseByValues(body: *Body, declared: Module.Declared, name: []const u8, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (shownType(declared, wanted)) |type_| return caseOf(body, type_, name, given, span);

    const enumeration = &declared.item.is.enumeration;
    const case = for (enumeration.cases) |*case| {
        if (std.mem.eql(u8, case.name.text, name)) break case;
    } else return body.fail(span, "{s} has no .{s}", .{ enumeration.name.text, name });
    if (given.len == 0) return body.fail(span, "say which types it has, such as {s}<int>.{s}", .{ enumeration.name.text, name });

    const checked = try body.checker.arena.alloc(?*const Expr, case.carries.len);
    const type_ = try typeByValues(body, declared, .{ .generics = enumeration.generics, .receives = case.carries }, given, checked, span);
    const made = type_.is.enumeration;
    try declarations.readyEnum(body.checker, made);
    const index = made.caseIndex(name).?;
    const filled = try fieldsWith(body, made.cases[index].carries, given, checked, span);
    return body.expr(type_, .{ .case = .{ .index = index, .carries = filled.values } });
}

/// Those that were looked at for this are left in `checked`.
fn typeByValues(body: *Body, declared: Module.Declared, written: generics.Written, given: Arguments, checked: []?*const Expr, span: Span) Error!*const Type {
    @memset(checked, null);
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    const ordered = try arguments.order(body, try placesOf(body, written.receives), given, span);
    const own = try generics.givenByValues(body, scope, written, ordered, checked, span);
    return (try declarations.typeOfItem(body.checker, body.scope, declared, own, span)).?;
}

const Self = struct { value: *const Expr, span: Span };

fn onDeclared(body: *Body, written: *const tree.Function, scope: Scope, self: ?Self, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    const checker = body.checker;
    const places = try placesOf(body, written.receives);
    const ordered = try arguments.order(body, places, given, span);
    const checked = try checker.arena.alloc(?*const Expr, places.len);
    @memset(checked, null);
    const with = try generics.scopeWith(body, scope, written, ordered, checked, wanted, span);
    const function = try functions.functionOf(checker, .{ .function = written }, with, if (self) |of| of.value.type else null);

    return callOf(body, function, self, places, ordered, checked, span);
}

/// It is written inside of this function, or around it.
fn onNested(body: *Body, function: *Function, given: Arguments, span: Span) Error!*const Expr {
    if (function.progress == .started) return body.fail(span, "say what {s} gives, because it needs itself", .{function.name});
    const places = try placesOf(body, function.declared.function.receives);
    const ordered = try arguments.order(body, places, given, span);
    const checked = try body.checker.arena.alloc(?*const Expr, places.len);
    @memset(checked, null);
    const self: ?Self = if (function.self == null) null else .{ .value = try values.selfValue(body, span), .span = span };
    return callOf(body, function, self, places, ordered, checked, span);
}

/// `checked` has those that were looked at already, to find out which function this is.
fn callOf(body: *Body, usual: *Function, self: ?Self, places: []const Place, ordered: Ordered, checked: []const ?*const Expr, span: Span) Error!*const Expr {
    const checker = body.checker;
    const receives = usual.receives[0..places.len];
    const types = try checker.arena.alloc(*const Type, places.len);
    for (receives, types) |received, *type_| type_.* = received.local.type;
    try arguments.need(body, places, types, ordered);

    const call_id = checker.newId();
    const first = checker.changes.items.len;
    const found = try checker.arena.alloc(*const Expr, places.len);
    for (receives, ordered, checked, found) |received, argument, already, *to| {
        const type_ = received.local.type;
        const value = argument orelse {
            to.* = try constants.inScope(checker, usual.scope, received.default.?, type_);
            continue;
        };
        const is_ready = already != null and isUsedAgain(already.?, received.local);
        const fitting = if (is_ready and failing.isLike(already.?.type, type_)) already else if (is_ready) try tryFit(body, already.?, type_, value.value.span) else null;
        to.* = fitting orelse try arguments.value(body, call_id, value, received.local);
    }
    const through = try failing.Through.of(body, usual, found, span);
    const is_known = !usual.native or usual.scope.module == checker.core;
    if (through != null and !is_known) return body.fail(span, "{s} is written in Zig, and does not know what to do when this fails", .{usual.name});
    const function = if (through) |fails| try functions.withThrough(checker, usual, fails) else usual;
    if (self) |of| try changes.need(body, of.value, call_id, function, of.span);
    try changes.needCall(body, function, span);
    const in_call: changes.Some = .{ .from = first, .to = checker.changes.items.len };
    for (found) |given| if (contents.isLent(given)) {
        const inside = contents.whatIsWrittenHere(given);
        try checker.contents.append(checker.arena, .{ .function = function, .by = body.function, .call = call_id, .in_call = in_call, .written_here = inside });
    };
    const all = try std.mem.concat(checker.arena, *const Expr, &.{ found, try nested.given(body, function, span) });
    const value = try body.expr(function.gives, .{ .call = .{ .function = function, .self = if (self) |of| of.value else null, .values = all } });
    const is_only_through = function.through != null and usual.gives.is != .fails and !failing.isSaid(all);
    return if (is_only_through) failing.handOn(body, value, span) else value;
}

/// Whatever is lent has to say so with &, unless it is a function that is written there.
fn isUsedAgain(already: *const Expr, to: *const program.Local) bool {
    return if (to.is_only_called) contents.isWrittenHere(already) else !to.lent;
}

fn placesOf(body: *Body, receives: []const tree.Field) Error![]const Place {
    const places = try body.checker.arena.alloc(Place, receives.len);
    for (receives, places) |field, *place| {
        place.* = .{ .name = field.name.text, .optional = field.value != null, .unnamed = field.unnamed };
    }
    return places;
}

fn onFunctionValue(body: *Body, of: *const Expr, given: Arguments, span: Span) Error!*const Expr {
    if (of.type.is != .function) return body.fail(span, "{f} cannot be called", .{of.type});
    const function = of.type.is.function;
    if (given.len != function.receives.len) return body.fail(span, "wanted {d} values, found {d}", .{ function.receives.len, given.len });

    const found = try body.checker.arena.alloc(*const Expr, given.len);
    for (given, function.receives, found) |*argument, type_, *to| {
        if (argument.name) |name| return body.fail(name.span, "what this function receives has no names", .{});
        if (argument.is_contents) try contents.needPlace(body, type_, argument.value.span);
        to.* = try arguments.kept(body, argument, type_);
    }
    try changes.needAnyCall(body, span);
    const value = try body.expr(function.gives, .{ .call_value = .{ .of = of, .values = found } });
    const hands_on = of.is == .local and of.is.local.hands_on;
    return if (hands_on) failing.handOn(body, value, span) else value;
}

/// `Circle(radius: 2)`
fn make(body: *Body, type_: *const Type, given: Arguments, span: Span) Error!*const Expr {
    return makeWith(body, type_, given, null, span);
}

fn failTooEarly(body: *Body, type_: *const Type, span: Span) Error {
    return body.fail(span, "every {f} would make another one here, without an end", .{type_});
}

/// `checked` has those that were looked at already, to find out which type this is.
fn makeWith(body: *Body, type_: *const Type, given: Arguments, checked: ?[]const ?*const Expr, span: Span) Error!*const Expr {
    const structure = switch (type_.is) {
        .structure => |structure| structure,
        .thing => |thing| blk: {
            try things.ready(body.checker, thing);
            if (thing.progress == .started) return failTooEarly(body, type_, span);
            break :blk thing.fields;
        },
        else => return body.fail(span, "{f} is not made this way", .{type_}),
    };
    if (!structure.declared.native) try declarations.readyStruct(body.checker, structure);
    if (structure.progress == .started) return failTooEarly(body, type_, span);
    const is_own = structure.scope.module == body.scope.module;
    const fits = !structure.declared.native and given.len <= structure.fields.len;
    if (is_own and !fits) {
        if (names.hiddenBehind(body.scope, type_.name)) |hidden| return body.fail(span, "this cannot be made like that{f}", .{hidden});
    }
    if (structure.declared.native) return body.fail(span, "only its own library makes a {f}", .{type_});

    const found = try fieldsWith(body, structure.fields, given, checked, span);
    if (structure.scope.module != body.scope.module) {
        for (structure.fields, found.ordered) |field, argument| {
            if (argument) |value| try values.needPublic(body, structure.scope.module, field.public, field.name, value.value.span);
        }
    }
    return body.expr(type_, .{ .make = found.values });
}

const Filled = struct { ordered: []const ?*const tree.Argument, values: []const *const Expr };

pub fn fields(body: *Body, list: []const program.Field, given: Arguments, span: Span) Error!Filled {
    return fieldsWith(body, list, given, null, span);
}

fn fieldsWith(body: *Body, list: []const program.Field, given: Arguments, checked: ?[]const ?*const Expr, span: Span) Error!Filled {
    const arena = body.checker.arena;
    const places = try arena.alloc(Place, list.len);
    const types = try arena.alloc(*const Type, list.len);
    for (list, places, types) |field, *place, *type_| {
        place.* = .{ .name = field.name, .optional = field.default != null, .unnamed = field.unnamed };
        type_.* = field.type;
    }
    const ordered = try arguments.order(body, places, given, span);
    try arguments.need(body, places, types, ordered);

    const found = try arena.alloc(*const Expr, list.len);
    for (list, ordered, found, 0..) |field, argument, *to, i| {
        const value = argument orelse {
            to.* = field.default.?;
            continue;
        };
        const already = if (checked) |all| all[i] else null;
        const fitting = if (already) |known| try tryFit(body, known, field.type, value.value.span) else null;
        to.* = fitting orelse try arguments.kept(body, value, field.type);
    }
    return .{ .ordered = ordered, .values = found };
}

/// `.number(3)`, where the type is known.
pub fn shortCase(body: *Body, name: []const u8, given: Arguments, wanted: ?*const Type, span: Span) Error!*const Expr {
    const type_ = wanted orelse return body.fail(span, "nothing here says which type .{s} belongs to", .{name});
    const value = if (type_.is == .fails) type_.is.fails.value else type_;
    return caseOf(body, value.present(), name, given, span);
}

pub fn caseOf(body: *Body, type_: *const Type, name: []const u8, given: Arguments, span: Span) Error!*const Expr {
    if (type_.isThing() and given.len == 0) return things.ofType(body, type_, name, span);
    if (type_.is != .enumeration) return body.fail(span, "{f} has no .{s}", .{ type_, name });
    const enumeration = type_.is.enumeration;
    try declarations.readyEnum(body.checker, enumeration);
    const index = enumeration.caseIndex(name) orelse {
        if (std.mem.eql(u8, name, "all") and given.len == 0) return everyCase(body, enumeration, span);
        return body.fail(span, "{f} has no .{s}{f}", .{ type_, name, close.among(name, enumeration.cases) });
    };
    const filled = try fields(body, enumeration.cases[index].carries, given, span);
    return body.expr(type_, .{ .case = .{ .index = index, .carries = filled.values } });
}

/// `Weekday.all`, in the order in which they are written.
fn everyCase(body: *Body, enumeration: *const program.Enum, span: Span) Error!*const Expr {
    const cases = try body.checker.arena.alloc(*const Expr, enumeration.cases.len);
    for (enumeration.cases, cases, 0..) |case, *to, index| {
        if (case.carries.len > 0) return body.fail(span, "{s}.all cannot know what .{s} carries", .{ enumeration.name, case.name });
        to.* = try body.expr(enumeration.type, .{ .case = .{ .index = index, .carries = &.{} } });
    }
    return body.expr(try body.checker.types.list(enumeration.type), .{ .list = cases });
}

/// What no library can say in kaflang.
const Known = enum {
    floor,
    ceil,
    round,
    sqrt,
    abs,
    crash,

    fn call(self: Known, body: *Body, given: Arguments, span: Span) Error!*const Expr {
        const written = try onlyOne(body, given, span);
        if (self == .crash) {
            const why = try values.settled(body, written, try body.plain(.text));
            return body.expr(try body.plain(.never), .{ .crash = why });
        }

        const value = try values.settled(body, written, null);
        const number = value.type.number() orelse return body.fail(written.span, "wanted a number, found {f}", .{value.type});
        if (self == .abs) return body.expr(value.type, .{ .abs = value });
        if (self == .sqrt) return root(body, value, number, written.span);
        if (number.whole) return body.fail(written.span, "{f} is whole already", .{value.type});
        return body.expr(try body.checker.types.number(Number.int.with(number.unit).sideBySide(number.wide)), .{ .round = .{
            .how = switch (self) {
                .floor => .floor,
                .ceil => .ceil,
                .round => .round,
                .sqrt, .abs, .crash => unreachable,
            },
            .value = value,
        } });
    }
};

/// Of `m*m` it is `m`.
fn root(body: *Body, value: *const Expr, number: Number, span: Span) Error!*const Expr {
    const unit = try number.unit.root(body.checker.arena) orelse return body.fail(span, "nothing times itself is {f}", .{number.unit});
    const kind = if (number.whole) Number.float.sideBySide(number.wide) else number;
    const plain = try body.checker.types.number(kind.with(number.unit));
    const of = if (number.whole) try body.expr(plain, .{ .convert = value }) else value;
    return body.expr(try body.checker.types.number(kind.with(unit)), .{ .sqrt = of });
}

fn onlyOne(body: *Body, given: Arguments, span: Span) Error!*const tree.Expr {
    const is_one = given.len == 1 and given[0].name == null;
    return if (is_one) given[0].value else body.fail(span, "wanted one value here", .{});
}

/// `u8(total)` and `string(letters)`
fn failNoNumber(body: *Body, from: *const Type, wanted: Number, span: Span) Error {
    const way = if (wanted.whole) "toInt" else "toFloat";
    return switch (from.is) {
        .text => body.fail(span, "a text may hold no number, so .{s}() behind it gives one that may be missing", .{way}),
        .boolean => body.fail(span, "a bool is no number. Write ? 1 : 0 behind it", .{}),
        .maybe => body.fail(span, "{f} may be missing. Write ?? and what it is then", .{from}),
        else => body.fail(span, "{f} is no number", .{from}),
    };
}

fn converted(body: *Body, is: Type.Is, given: Arguments, span: Span) Error!*const Expr {
    if (is == .number and is.number.wide > 1) return body.fail(span, "a vec{d} is written as its parts in brackets: ({s})", .{ is.number.wide, "x, y, z, w"[0 .. is.number.wide * 3 - 2] });
    const written = try onlyOne(body, given, span);
    const value = try values.settled(body, written, null);
    const from = value.type;
    const to = try body.plain(is);
    if (from == to) {
        // What is a `T` there can be anything.
        const is_general = body.scope.given.len > 0;
        return if (is_general) value else body.fail(span, "this is a {f} already", .{to});
    }

    switch (is) {
        .text => {
            const is_made_of = from.is == .list and (from.is.list.is == .letter or from.is.list == try body.checker.types.number(Number.called("u8").?));
            if (is_made_of) return body.expr(to, .{ .convert = value });
            return body.expr(to, .{ .join = try body.checker.arena.dupe(*const Expr, &.{value}) });
        },
        .number => |number| {
            if (from.is == .letter and number.whole) return body.expr(to, .{ .convert = value });
            const source = from.number() orelse return failNoNumber(body, from, number, written.span);
            if (source.wide > 1) return body.fail(written.span, "{f} is more than one number", .{from});
            if (number.whole and !source.whole) return body.fail(written.span, "say how: floor( ), ceil( ) or round( )", .{});
            return body.expr(try body.checker.types.number(number.with(source.unit)), .{ .convert = value });
        },
        .letter => {
            const is_whole = from.is == .number and from.is.number.whole;
            if (is_whole) return body.expr(to, .{ .convert = value });
        },
        else => {},
    }
    return body.fail(written.span, "{f} does not become {f}", .{ from, to });
}
