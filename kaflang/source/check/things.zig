//! Things: there is only one of each, and only it changes what it holds.
const std = @import("std");
const tree = @import("../tree.zig");
const calls = @import("calls.zig");
const close = @import("close.zig");
const declarations = @import("declarations.zig");
const functions = @import("functions.zig");
const handlers = @import("handlers.zig");
const kinds = @import("kinds.zig");
const offers = @import("offers.zig");
const program = @import("program.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Module = @import("modules.zig").Module;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Thing = program.Thing;
const Type = @import("types.zig").Type;

pub fn typeOf(checker: *Checker, declared: Module.Declared) Error!*const Type {
    const key = try checker.keyOf(declared.item, null, &.{}, &.{});
    if (checker.types_made.get(key)) |known| return known;

    const written = &declared.item.is.thing;
    const scope: Scope = .{ .module = declared.module, .file = declared.file };
    const thing = try checker.new(Thing{
        .name = written.name.text,
        .id = checker.newId(),
        .declared = written,
        .scope = scope,
        .kind = try kinds.called(checker, scope, written.kind),
    });
    thing.type = try checker.types.of(.{ .thing = thing });
    try checker.types_made.put(checker.arena, key, thing.type);
    try needOwnName(checker, thing);
    try checker.program.things.append(checker.arena, thing);
    try thing.kind.things.append(checker.arena, thing);
    try checker.unchecked_things.append(checker.arena, thing);
    return thing.type;
}

/// A library that keeps the things itself knows them by their names, also when the program has changed.
fn needOwnName(checker: *Checker, thing: *const Thing) Error!void {
    if (!thing.kind.declared.native) return;
    for (thing.kind.things.items) |other| {
        if (!std.mem.eql(u8, other.name, thing.name)) continue;
        const source = other.scope.file.source;
        const line, _ = source.lineAndColumn(other.declared.name.span.from);
        return checker.fail(thing.scope, thing.declared.name.span, "there is already a {s} {s}, in {s}:{d}, and {s} knows them by their names", .{
            thing.kind.declared.name.text,
            thing.name,
            source.path,
            line,
            thing.kind.scope.module.name,
        });
    }
}

/// Everything that it does, also what nobody asks for.
pub fn check(checker: *Checker, thing: *Thing) Error!void {
    try ready(checker, thing);
    try handlers.ready(checker, thing);
    try declarations.checkFunctions(checker, thing.scope, thing.type, thing.declared.members);
    try offers.answer(checker, thing);

    var index: usize = 0;
    for (thing.declared.members) |member| if (member == .state) {
        try declarations.checkFunctions(checker, inState(thing.scope, index), thing.type, member.state.members);
        index += 1;
    };
}

pub fn inState(scope: Scope, index: usize) Scope {
    var inside = scope;
    inside.state = index;
    return inside;
}

pub fn ready(checker: *Checker, thing: *Thing) Error!void {
    if (!try declarations.begin(&thing.progress)) return;
    errdefer thing.progress = .broken;
    const scope = thing.scope;
    const declared = thing.declared;
    try needDifferentNames(checker, thing);

    var body: Body = .{ .checker = checker, .scope = scope };
    thing.settings = (try calls.fields(&body, thing.kind.settings, declared.values, declared.name.span)).values;

    var fields: std.ArrayList(program.Field) = .empty;
    try fields.appendSlice(checker.arena, try declarations.fieldsOf(checker, scope, declared.receives));
    try fields.appendSlice(checker.arena, try declarations.ownFields(checker, scope, declared.members));
    if (try stateField(checker, thing)) |state| {
        thing.state_field = fields.items.len;
        try fields.append(checker.arena, state);
    }
    thing.fields = try structOf(checker, thing.name, scope, fields.items);
    if (thing.kind.declared.native) try needFixedSize(checker, thing, fields.items);
    thing.progress = .ready;
}

/// A library that keeps things itself copies, saves and sends them as they are.
fn needFixedSize(checker: *Checker, thing: *const Thing, fields: []const program.Field) Error!void {
    for (fields) |field| {
        const wrong = try declarations.partWithoutSize(checker, field.type) orelse continue;
        const kind = thing.kind;
        return checker.fail(thing.scope, thing.declared.name.span, "{s} keeps every {s} itself, where a {f} has no room, and {s} holds one", .{
            kind.scope.module.name,
            kind.declared.name.text,
            wrong,
            field.name,
        });
    }
}

/// A struct that nobody wrote.
fn structOf(checker: *Checker, name: []const u8, scope: Scope, fields: []const program.Field) Error!*program.Struct {
    const declared = try checker.new(tree.Struct{
        .name = .{ .text = name, .span = .{ .from = 0, .to = 0 } },
        .generics = &.{},
        .follows = &.{},
        .members = &.{},
    });
    const made = try checker.new(program.Struct{
        .name = name,
        .id = checker.newId(),
        .declared = declared,
        .scope = scope,
        .progress = .ready,
        .fields = fields,
    });
    made.type = try checker.types.of(.{ .structure = made });
    try checker.program.structs.append(checker.arena, made);
    return made;
}

/// Which state it is in, as an enum. It begins in the first.
fn stateField(checker: *Checker, thing: *Thing) Error!?program.Field {
    var cases: std.ArrayList(program.Enum.Case) = .empty;
    for (thing.declared.members) |member| if (member == .state) {
        try cases.append(checker.arena, try stateOf(checker, thing, member.state));
    };
    if (cases.items.len == 0) return null;

    const name = try std.fmt.allocPrint(checker.arena, "{s}.State", .{thing.name});
    const declared = try checker.new(tree.Enum{
        .name = .{ .text = name, .span = thing.declared.name.span },
        .generics = &.{},
        .has = &.{},
        .follows = &.{},
        .cases = &.{},
        .members = &.{},
    });
    const made = try checker.new(program.Enum{
        .name = name,
        .id = checker.newId(),
        .declared = declared,
        .scope = thing.scope,
        .progress = .ready,
        .cases = cases.items,
    });
    made.type = try checker.types.of(.{ .enumeration = made });
    try checker.program.enums.append(checker.arena, made);
    return .{ .name = "state", .type = made.type, .default = try firstState(checker, thing, made), .public = true };
}

/// What it carries, and what it has besides.
fn stateOf(checker: *Checker, thing: *Thing, state: tree.State) Error!program.Enum.Case {
    var fields: std.ArrayList(program.Field) = .empty;
    try fields.appendSlice(checker.arena, try declarations.fieldsOf(checker, thing.scope, state.carries));
    try fields.appendSlice(checker.arena, try declarations.ownFields(checker, thing.scope, state.members));

    const name = try std.fmt.allocPrint(checker.arena, "{s}.{s}", .{ thing.name, state.name.text });
    const inside = try structOf(checker, name, thing.scope, fields.items);
    return .{ .name = state.name.text, .carries = inside.fields, .inside = inside };
}

fn firstState(checker: *Checker, thing: *Thing, states: *program.Enum) Error!*const Expr {
    const first = states.cases[0];
    const carries = try checker.arena.alloc(*const Expr, first.carries.len);
    for (first.carries, carries) |field, *value| {
        value.* = field.default orelse
            return checker.fail(thing.scope, thing.declared.name.span, "a {s} begins as {s}, so {s} needs a value there", .{ thing.name, first.name, field.name });
    }
    return checker.new(Expr{ .type = states.type, .is = .{ .case = .{ .index = 0, .carries = carries } } });
}

/// Inside of a state everything has its own name too.
fn needDifferentNames(checker: *Checker, thing: *const Thing) Error!void {
    const declared = thing.declared;
    var outside: Names = .{ .checker = checker, .scope = thing.scope, .kind = thing.kind };
    for (declared.receives) |field| try outside.add(field.name);
    for (declared.members) |member| try outside.addMember(member);

    for (declared.members) |member| if (member == .state) {
        var inside: Names = .{ .checker = checker, .scope = thing.scope, .outside = &outside };
        for (member.state.carries) |field| try inside.add(field.name);
        for (member.state.members) |each| try inside.addMember(each);
    };
}

/// Those that are taken already.
pub const Names = struct {
    checker: *Checker,
    scope: Scope,
    kind: ?*const program.Kind = null,
    outside: ?*const Names = null,
    known: std.StringHashMapUnmanaged(Span) = .empty,

    pub fn addMember(self: *Names, member: tree.Member) Error!void {
        switch (member) {
            .handler, .statement => {},
            .state => |state| {
                if (self.outside != null) return self.checker.fail(self.scope, state.name.span, "a state has no states inside", .{});
                try self.add(state.name);
            },
            inline .field, .function => |named| try self.add(named.name),
        }
    }

    pub fn add(self: *Names, name: tree.Name) Error!void {
        if (self.kind) |kind| if (kind.offerIndex(name.text)) |index| if (kind.offers[index].isNative()) {
            return self.checker.fail(self.scope, name.span, "every {s} has a {s} already", .{ kind.declared.name.text, name.text });
        };
        const is_built_in = std.mem.eql(u8, name.text, "state") or std.mem.eql(u8, name.text, "remove");
        if (is_built_in) return self.checker.fail(self.scope, name.span, "every {s} has a {s} already", .{ if (self.kind) |kind| kind.declared.name.text else "thing", name.text });

        const other = self.known.get(name.text) orelse if (self.outside) |outside| outside.known.get(name.text) else null;
        if (other) |taken| return self.checker.failTaken(self.scope, name.text, name.span, taken);
        try self.known.put(self.checker.arena, name.text, name.span);
    }
};

/// What it holds, as a struct.
pub fn held(body: *Body, of: *const Expr) Error!*const Expr {
    return body.expr(of.type.is.thing.fields.type, .{ .held = of });
}

pub fn fieldOf(body: *Body, of: *const Expr, index: usize) Error!*const Expr {
    const type_ = of.type.is.thing.fields.fields[index].type;
    return body.expr(type_, .{ .field = .{ .of = try held(body, of), .index = index } });
}

/// `alive`, which is missing when it is in another state.
pub fn stateFromOutside(body: *Body, of: *const Expr, index: usize) Error!*const Expr {
    const thing = of.type.is.thing;
    const inside = thing.states().?.cases[index].inside.?;
    const type_ = try body.checker.types.maybe(inside.type);
    return body.expr(type_, .{ .in_state = .{ .of = try fieldOf(body, of, thing.state_field.?), .index = index } });
}

pub fn fieldOfState(body: *Body, of: *const Expr, state: usize, index: usize, span: Span) Error!*const Expr {
    const thing = of.type.is.thing;
    const inside = thing.states().?.cases[state].inside.?;
    const around = try body.expr(inside.type, .{ .inside_state = .{ .of = try fieldOf(body, of, thing.state_field.?), .index = state, .span = span } });
    return body.expr(inside.fields[index].type, .{ .field = .{ .of = around, .index = index } });
}

/// `Player.all` and `Player.max`
pub fn ofType(body: *Body, type_: *const Type, name: []const u8, span: Span) Error!*const Expr {
    if (std.mem.eql(u8, name, "all")) return body.expr(try body.checker.types.list(type_), .everyone);
    if (type_.is == .thing) {
        const thing = type_.is.thing;
        try ready(body.checker, thing);
        for (thing.kind.settings, thing.settings) |setting, value| {
            if (std.mem.eql(u8, setting.name, name)) return value;
        }
    }
    return body.fail(span, "{f} has no {s}{f}", .{ type_, name, close.toSetting(name, type_) });
}
