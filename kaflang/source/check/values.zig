//! What an expression means, and which type it has.
const std = @import("std");
const tree = @import("../tree.zig");
const callable = @import("callable.zig");
const calls = @import("calls.zig");
const changes = @import("changes.zig");
const close = @import("close.zig");
const constants = @import("constants.zig");
const declarations = @import("declarations.zig");
const failing = @import("failing.zig");
const functions = @import("functions.zig");
const handlers = @import("handlers.zig");
const hiding = @import("hiding.zig");
const interfaces = @import("interfaces.zig");
const literals = @import("literals.zig");
const matches = @import("matches.zig");
const members = @import("members.zig");
const names = @import("names.zig");
const nested = @import("nested.zig");
const offers = @import("offers.zig");
const operators = @import("operators.zig");
const program = @import("program.zig");
const statements = @import("statements.zig");
const things = @import("things.zig");
const Block = @import("code.zig").Block;
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Local = program.Local;
const Module = @import("modules.zig").Module;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const Way = @import("ways.zig").Way;
const fit = @import("fit.zig").fit;
const tryFit = @import("fit.zig").tryFit;

/// A value that cannot fail any more, of the wanted type.
pub fn settled(body: *Body, written: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const type_ = wanted orelse return adapted(body, written, null);
    if (type_.is == .array and (isSingle(written) or isOneForAll(written, type_.is.array))) {
        return body.expr(type_, .{ .fill = try settled(body, written, type_.is.array.of) });
    }
    return fit(body, try unfailing(body, try rawAs(body, written, type_, true), written.span), type_, written.span);
}

/// What it becomes when that is possible, and else what it is by itself.
pub fn gladly(body: *Body, written: *const tree.Expr, like: ?*const Type) Error!*const Expr {
    const value = try adapted(body, written, like);
    return if (like) |type_| try tryFit(body, value, type_, written.span) orelse value else value;
}

/// For what stands inside of a value: as strict as with the value itself.
pub fn within(body: *Body, written: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    return if (body.insists) settled(body, written, wanted) else adapted(body, written, wanted);
}

/// `var buffer: [u8; 64] = 0` puts it everywhere.
/// `[[string]; Side] = []`. The values of several cases would stand behind their names.
fn isOneForAll(written: *const tree.Expr, array: Type.Array) bool {
    if (array.cases == null) return false;
    return switch (written.is) {
        .list => array.of.is == .list or array.of.is == .array,
        .map => |pairs| pairs.len == 0 and array.of.is == .map,
        else => false,
    };
}

fn isSingle(written: *const tree.Expr) bool {
    return switch (written.is) {
        .letter, .text, .boolean, .null, .case => true,
        else => isBareNumber(written),
    };
}

/// Like `settled`, but what does not fit keeps its own type.
pub fn adapted(body: *Body, written: *const tree.Expr, like: ?*const Type) Error!*const Expr {
    return unfailing(body, try rawAs(body, written, like, false), written.span);
}

fn rawAs(body: *Body, written: *const tree.Expr, wanted: ?*const Type, insists: bool) Error!*const Expr {
    const around = body.insists;
    body.insists = insists;
    defer body.insists = around;
    return raw(body, written, wanted);
}

/// A line that only does something. What it gives is dropped, so nothing has to stand in for it after a mistake.
pub fn done(body: *Body, written: *const tree.Expr) Error!*const Expr {
    if (written.is == .failed) return caught(body, written.is.failed, null, .dropped);
    return adapted(body, written, null);
}

fn unfailing(body: *Body, value: *const Expr, span: Span) Error!*const Expr {
    if (value.type.is != .fails) return value;
    const seen = body.tries orelse return body.fail(span, "this may fail. Put try before it or catch after it", .{});
    seen.* = true;
    if (body.failing) |handed_on| return handed_on.tries(body, value, span);
    if (body.stays) |stays| return body.fail(span, "{s} cannot leave", .{stays});

    const fails = value.type.is.fails;
    const gives = body.gives orelse return body.fail(span, "say what this function gives, because it may fail", .{});
    if (gives.is != .fails) return body.fail(span, "try hands a mistake on, so this function has to give {f}!", .{gives});
    if (gives.is.fails.mistake) |allowed| if (fails.mistake != allowed) {
        const found = if (fails.mistake) |mistake| mistake.name else "anything";
        return body.fail(span, "this fails with {s}, and the function only with {f}", .{ found, allowed });
    };

    const becomes_any = gives.is.fails.mistake == null and fails.mistake != null;
    if (becomes_any) {
        const any = try interfaces.anyMistake(body.checker, body.scope, span);
        _ = try interfaces.answer(body.checker, any.is.interface, fails.mistake.?, body.scope, span);
    }
    return body.expr(fails.value, .{ .attempt = value });
}

/// `-3`, and not `3.0`
pub fn isWhole(written: *const tree.Expr) bool {
    if (inBrackets(written)) |inside| return isWhole(inside);
    return if (written.is == .minus) isWhole(written.is.minus) else written.is == .whole;
}

pub fn isBareNumber(written: *const tree.Expr) bool {
    return switch (written.is) {
        .whole => |whole| whole.unit.len == 0,
        .decimal => |decimal| decimal.unit.len == 0,
        .minus => |inside| isBareNumber(inside),
        .tuple => if (inBrackets(written)) |inside| isBareNumber(inside) else false,
        else => false,
    };
}

/// `(a + b)` is no tuple.
pub fn inBrackets(written: *const tree.Expr) ?*const tree.Expr {
    if (written.is != .tuple) return null;
    const tuple = written.is.tuple;
    const is_only_brackets = tuple.values.len == 1 and tuple.values[0].name == null and tuple.unit.len == 0;
    return if (is_only_brackets) tuple.values[0].value else null;
}

/// May still fail. `wanted` only helps to understand numbers, `.case` and lists.
pub fn raw(body: *Body, written: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const around = body.at;
    body.at = beginning(written);
    defer body.at = around;

    const value = try understood(body, written, wanted);
    if (value.type.holdsNothing() and !body.scope.isForNothing()) return body.fail(written.span, "there is nothing to keep in {f}. Whoever only wants to do something with each takes a loop", .{value.type});
    return value;
}

/// A long chain of calls is on many lines, and each call is where its name is.
fn beginning(written: *const tree.Expr) u32 {
    return switch (written.is) {
        .call => |call| beginning(call.of),
        .member => |member| member.name.span.from,
        else => written.span.from,
    };
}

fn understood(body: *Body, written: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const span = written.span;
    if (inBrackets(written)) |inside| return raw(body, inside, wanted);
    return switch (written.is) {
        .whole => |whole| literals.whole(body, whole.value, whole.unit, wanted, span),
        .decimal => |decimal| literals.decimal(body, decimal.digits, decimal.unit, wanted, span),
        .text => |pieces| literals.text(body, pieces),
        .letter => |letter| body.expr(try body.plain(.letter), .{ .letter = letter }),
        .boolean => |boolean| body.expr(try body.plain(.boolean), .{ .boolean = boolean }),
        .null => body.expr(try body.plain(.null), .null),
        .self => selfValue(body, span),
        .case => |name| calls.shortCase(body, name, &.{}, wanted, span),
        .name => |name| named(body, name.text, span),
        .tuple => |tuple| literals.tuple(body, tuple.values, tuple.unit, wanted, span),
        .list => |items| literals.list(body, items, wanted, span),
        .repeated => |repeated| literals.repeated(body, repeated.value, repeated.count, wanted),
        .map => |pairs| literals.map(body, pairs, wanted, span),
        .member => memberOf(body, written, wanted),
        .call => |call| calls.call(body, call, wanted, span),
        .index => |index| indexed(body, index.of, index.values, span),
        .as => |as| asked(body, as.of, as.type, span),
        .two => operators.two(body, written),
        .not => |inside| {
            const boolean = try body.plain(.boolean);
            return body.expr(boolean, .{ .not = try settled(body, inside, boolean) });
        },
        .minus => |inside| minus(body, inside, wanted),
        .flip => |inside| flip(body, inside),
        .lend => body.fail(span, "& lends something for the length of a call, so it only stands between its brackets", .{}),
        .@"try" => |inside| tried(body, inside, wanted, span),
        .wait => |inside| handlers.wait(body, inside, wanted, span),
        .choice => |choice| chosen(body, choice.condition, choice.yes, choice.no, wanted),
        .missing => |missing| orElse(body, missing.of, missing.then, wanted),
        .failed => |failed| caught(body, failed, wanted, .used),
        .function => |function| givenWanted(body, function.receives, function.body, wanted, span),
        .match => |match| matches.match(body, match, wanted, span),
        .leave => |leave| body.expr(try body.plain(.never), .{ .leave = try statements.leaving(body, leave, span) }),
    };
}

pub fn selfValue(body: *Body, span: Span) Error!*const Expr {
    const local = try body.useSelf() orelse return body.fail(span, "there is no self here", .{});
    return body.expr(local.type, .{ .local = local });
}

fn failUnknown(body: *Body, name: []const u8, span: Span) Error {
    if (names.builtIn(name) != null) return body.fail(span, "{s} is a type, and no value", .{name});
    return body.fail(span, "there is no {s} here{f}", .{ name, close.toValue(body, name).orElsewhere() });
}

pub fn named(body: *Body, name: []const u8, span: Span) Error!*const Expr {
    if (try body.use(name)) |local| {
        if (local.function) |function| return nested.asValue(body, function, span);
        if (local.is_only_called) return body.fail(span, "{s} is only lent. It can be called, or lent on with &", .{name});
        return body.expr(local.type, .{ .local = local });
    }
    if (try ofSelf(body, name, .read, span)) |found| return ofValue(body, found.of, found.member, name, span);
    if (try ofUsed(body, name, .read, span)) |found| return ofValue(body, found.of, found.member, name, span);

    const found = try names.find(body.checker, body.scope, name, span) orelse
        try names.findHidden(body.checker, body.scope, name, span) orelse
        return failUnknown(body, name, span);
    switch (found) {
        .given => |given| switch (given.is) {
            .number => |number| return body.expr(try body.checker.types.number(.int), .{ .whole = number }),
            .type => {},
        },
        .declared => |declared| if (try valueOfItem(body, declared, span)) |value| return value,
        .module => {},
    }
    return body.fail(span, "{s} is no value", .{name});
}

const Used = struct { of: *const Expr, member: members.Found };

/// With brackets behind it, or without.
const How = enum { read, called };

/// `radius` inside a struct means `self.radius`.
pub fn ofSelf(body: *Body, name: []const u8, how: How, span: Span) Error!?Used {
    const function = body.function orelse return null;
    const owner = function.self orelse return null;
    const found = try memberFrom(body, try body.expr(owner.type, .{ .local = owner }), name) orelse return null;
    if (how == .called and !try callable.isMember(body.checker, owner.type, found)) return null;
    return .{ .of = try selfValue(body, span), .member = found };
}

/// `using canvas: Canvas` makes `text()` mean `canvas.text()`.
pub fn ofUsed(body: *Body, name: []const u8, how: How, span: Span) Error!?Used {
    var found: ?Used = null;
    for (body.used.items) |local| {
        const member = try members.find(body.checker, local.type, name) orelse continue;
        if (how == .called and !try callable.isMember(body.checker, local.type, member)) continue;
        if (found) |other| {
            return body.fail(span, "both {f} and {f} have a {s}. Say which one is meant", .{ other.of.type, local.type, name });
        }
        try body.useReceived(local);
        found = .{ .of = try body.expr(local.type, .{ .local = local }), .member = member };
    }
    return found;
}

/// A thing sees also what the state holds that it is in.
pub fn memberFrom(body: *Body, of: *const Expr, name: []const u8) Error!?members.Found {
    const is_self = body.function != null and of.is == .local and of.is.local == body.function.?.self;
    if (is_self and of.type.is == .thing) if (body.scope.state) |state| {
        try things.ready(body.checker, of.type.is.thing);
        if (members.inState(of.type.is.thing, state, name)) |found| return found;
    };
    return members.find(body.checker, of.type, name);
}

/// A constant, or a function that is used as a value.
fn valueOfItem(body: *Body, declared: Module.Declared, span: Span) Error!?*const Expr {
    const checker = body.checker;
    switch (declared.item.is) {
        .constant => {
            const constant = try constants.constantOf(checker, declared);
            return try body.expr(constant.value.type, .{ .constant = constant });
        },
        .value => |*field| {
            const scope: program.Scope = .{ .module = declared.module, .file = declared.file };
            const function = try functions.functionOf(checker, .{ .value = field }, scope, null);
            return try body.expr(function.gives, .{ .call = .{ .function = function, .self = null, .values = &.{} } });
        },
        .function => |*function| {
            try hiding.use(checker, body.scope, declared, .read);
            if (function.generics.len > 0) return null;
            const scope: program.Scope = .{ .module = declared.module, .file = declared.file };
            const known = try functions.functionOf(checker, .{ .function = function }, scope, null);
            try changes.needNoWait(body, known, span);
            return try body.expr(try functions.typeOf(checker, known), .{ .named = known });
        },
        else => return null,
    }
}

fn memberOf(body: *Body, written: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const member = written.is.member;
    const name = member.name.text;

    if (try outsideName(body, member.of)) |outside| switch (outside) {
        .module => |module| {
            const declared = try names.inModule(body.checker, body.scope, module, name, member.name.span);
            return try valueOfItem(body, declared, member.name.span) orelse body.fail(member.name.span, "{s} is no value", .{name});
        },
        .type => |type_| return calls.caseOf(body, type_, name, &.{}, written.span),
        .open => |declared| return calls.caseByValues(body, declared, name, &.{}, wanted, written.span),
    };

    if (!member.maybe) return valueMember(body, try beforeDot(body, member.of), name, member.name.span);

    var way: Way = .{};
    return way.value(body, try way.memberOf(body, member));
}

/// What stands before a dot. A tuple of numbers has nothing itself, so `(x, 0m, z).length` asks the vector that it becomes.
pub fn beforeDot(body: *Body, written: *const tree.Expr) Error!*const Expr {
    return operators.sideBySide(body, try settled(body, written, null), written.span);
}

/// Something without a name of its own.
pub fn hidden(body: *Body, type_: *const Type, span: Span) Error!*Local {
    return body.checker.new(Local{ .name = "", .id = body.checker.newId(), .type = type_, .span = span });
}

/// `a?.name` is missing when `a` is.
pub fn whenThere(body: *Body, of: *const Expr, local: *Local, inside: *const Expr) Error!*const Expr {
    const type_ = try body.checker.types.maybe(inside.type);
    const then = if (inside.type == type_) inside else try body.expr(type_, .{ .convert = inside });
    return body.expr(type_, .{ .there = .{ .of = of, .local = local, .then = then } });
}

/// `open` is an enum with a `<T>`, and nobody said yet what that is.
const Outside = union(enum) { module: *Module, type: *const Type, open: Module.Declared };

/// When what stands before the dot is no value: a library, or a type.
pub fn outsideName(body: *Body, written: *const tree.Expr) Error!?Outside {
    if (written.is == .member) return typeInModule(body, written.is.member, written.span);
    if (written.is != .name) return null;
    const name = written.is.name;
    if (try body.use(name.text) != null) return null;

    const found = try names.find(body.checker, body.scope, name.text, written.span) orelse return moduleBehind(body, name.text, written.span);
    switch (found) {
        .module => |module| return .{ .module = module },
        .given => |given| return if (given.is == .type) .{ .type = given.is.type } else null,
        .declared => |declared| {
            // `water.Wave`, where `water` also has a function `water`.
            if (declared.item.is == .function) return moduleBehind(body, name.text, written.span);
            return typeOutside(body, declared, name.types, written.span);
        },
    }
}

/// `files` after `import files.*`, unless something nearer has that name.
fn moduleBehind(body: *Body, name: []const u8, span: Span) Error!?Outside {
    if (try isNearer(body, name, span)) return null;
    const module = try names.moduleCalled(body.checker, body.scope, name) orelse return null;
    return .{ .module = module };
}

/// Whether the function itself, or what it belongs to, has something of that name.
pub fn isNearer(body: *Body, name: []const u8, span: Span) Error!bool {
    return body.known(name) != null or try ofSelf(body, name, .read, span) != null or try ofUsed(body, name, .read, span) != null;
}

/// `files.Kind` in `files.Kind.folder`
fn typeInModule(body: *Body, member: @FieldType(tree.Expr.Is, "member"), span: Span) Error!?Outside {
    if (member.maybe) return null;
    const around = try outsideName(body, member.of) orelse return null;
    if (around != .module) return null;
    const declared = names.publicName(around.module, member.name.text) orelse return null;
    return typeOutside(body, declared, member.types, span);
}

fn typeOutside(body: *Body, declared: Module.Declared, types: []const tree.Type.Of, span: Span) Error!?Outside {
    const is_open = types.len == 0 and declared.item.is == .enumeration and declared.item.is.enumeration.generics.len > 0;
    if (is_open) return .{ .open = declared };

    const given = try names.givenTypes(body.checker, body.scope, types);
    const type_ = try declarations.typeOfItem(body.checker, body.scope, declared, given, span) orelse return null;
    return .{ .type = type_ };
}

pub fn valueMember(body: *Body, of: *const Expr, name: []const u8, span: Span) Error!*const Expr {
    if (of.type.is == .tuple) {
        for (of.type.is.tuple, 0..) |part, i| {
            const is_it = part.name != null and std.mem.eql(u8, part.name.?, name);
            if (is_it) return body.expr(part.type, .{ .field = .{ .of = of, .index = i } });
        }
    }
    const found = try memberFrom(body, of, name) orelse {
        if (of.type.is == .maybe) return body.fail(span, "{f} may be missing. Write ?.{s}", .{ of.type, name });
        return body.fail(span, "{f} has no {s}{f}", .{ of.type, name, close.toMember(body.checker, name, of.type).orElsewhere() });
    };
    return ofValue(body, of, found, name, span);
}

pub fn ofValue(body: *Body, of: *const Expr, found: members.Found, name: []const u8, span: Span) Error!*const Expr {
    switch (found) {
        .field => |index| {
            const structure = of.type.is.structure;
            const field = structure.fields[index];
            try needPublic(body, structure.scope.module, field.public, name, span);
            return body.expr(field.type, .{ .field = .{ .of = of, .index = index } });
        },
        .thing_field => |index| {
            const thing = of.type.is.thing;
            const is_public = thing.fields.fields[index].public or members.isOffered(of.type, name);
            try needPublic(body, thing.scope.module, is_public, name, span);
            return things.fieldOf(body, of, index);
        },
        .state => |index| {
            try needPublic(body, of.type.is.thing.scope.module, false, name, span);
            return things.stateFromOutside(body, of, index);
        },
        .state_field => |place| return things.fieldOfState(body, of, place.state, place.index, span),
        .setting => |index| return of.type.is.thing.settings[index],
        .offer => |index| return offers.value(body, of, index, span),
        .through => |way| return ofValue(body, try whatIsUsed(body, of, way.step.*, name, span), way.then.*, name, span),
        .clash => |both| return body.fail(span, "both {s} and {s} have a {s}. Say which one is meant", .{ both[0], both[1], name }),
        .handler => return body.fail(span, "{s} is reached from outside, with send or wait", .{name}),
        .remove => return body.fail(span, "remove is a function, so it has brackets", .{}),
        .part => |index| return body.expr(try body.checker.types.number(of.type.is.number.part()), .{ .field = .{ .of = of, .index = index } }),
        .case_field => |index| return body.expr(of.type.is.enumeration.has[index].type, .{ .case_field = .{ .of = of, .index = index } }),
        .promise => |index| {
            const promise = of.type.is.interface.promises[index];
            if (!promise.is_value) return body.fail(span, "{s} is a function, so it has brackets", .{name});
            try changes.needAsk(body, of, index, span);
            return body.expr(promise.gives, .{ .ask = .{ .of = of, .promise = index, .values = &.{} } });
        },
        .member => |member| {
            if (member.declared == .function) return body.fail(span, "{s} is a function, so it has brackets", .{name});
            try needPublic(body, member.scope.module, member.public or members.isOffered(of.type, name), name, span);
            const function = try functions.functionOf(body.checker, member.declared, member.scope, of.type);
            try changes.needCall(body, function, span);
            return body.expr(function.gives, .{ .call = .{ .function = function, .self = of, .values = &.{} } });
        },
    }
}

/// `body` in `using body = Body()`, on the way to `position`.
pub fn whatIsUsed(body: *Body, of: *const Expr, step: members.Found, name: []const u8, span: Span) Error!*const Expr {
    const fields, const owner = switch (of.type.is) {
        .thing => |thing| .{ thing.fields.fields, thing.scope.module },
        .structure => |structure| .{ structure.fields, structure.scope.module },
        else => unreachable,
    };
    const index = switch (step) {
        .thing_field, .field => |index| index,
        else => return ofValue(body, of, step, name, span),
    };
    const field = fields[index];
    const is_public = field.public or owner == body.scope.module or members.isOffered(of.type, name);
    if (!is_public) try body.checker.mistakes.add(body.scope.file.source, span, "{s} comes from {s}, which belongs to {s} alone. Only pub using {s} shows it to others", .{ name, field.name, owner.name, field.name });
    return ofValue(body, of, step, name, span);
}

pub fn needPublic(body: *Body, owner: *const Module, public: bool, name: []const u8, span: Span) Error!void {
    if (public or owner == body.scope.module) return;
    try names.sayHidden(body.checker, body.scope, owner, name, span);
}

fn indexed(body: *Body, written: *const tree.Expr, given: []const tree.Argument, span: Span) Error!*const Expr {
    const of = try settled(body, written, null);
    if (of.type.is == .map) return entryOf(body, of, given, span);
    if (of.type.isForCases()) return ofCase(body, of, given, span);

    const item = switch (of.type.is) {
        .list => |item| item,
        .array => |array| array.of,
        .text => return body.fail(span, "write .letters or .bytes to say what is meant", .{}),
        else => return body.fail(span, "{f} has nothing inside [ ]", .{of.type}),
    };
    if (given.len != 1 or given[0].name != null) return body.fail(span, "wanted one place inside [ ]", .{});

    const place = given[0].value;
    const int = try body.checker.types.number(.int);
    const at = try adapted(body, place, int);
    if (at.is == .whole and at.is.whole < 0) return body.fail(place.span, "a list begins at 0. Its last one is .last", .{});
    if (at.type.is != .range) return body.expr(item, .{ .item = .{ .of = of, .at = try fit(body, at, int, place.span) } });

    if (at.is != .range) return body.fail(place.span, "write the range here, such as 0..<3", .{});
    return body.expr(try body.checker.types.list(item), .{ .some = .{ .of = of, .range = at.is.range } });
}

/// `keys[.jump]`, which is always there.
fn ofCase(body: *Body, of: *const Expr, given: []const tree.Argument, span: Span) Error!*const Expr {
    const array = of.type.is.array;
    if (given.len != 1 or given[0].name != null) return body.fail(span, "wanted one {f} inside [ ]", .{array.cases.?});
    const case = try settled(body, given[0].value, array.cases);
    return body.expr(array.of, .{ .item = .{ .of = of, .at = case } });
}

/// `counts[word]` may be missing, and `counts[word, default: 0]` is not.
fn entryOf(body: *Body, of: *const Expr, given: []const tree.Argument, span: Span) Error!*const Expr {
    const map = of.type.is.map;
    const has_default = given.len == 2 and given[1].name != null and std.mem.eql(u8, given[1].name.?.text, "default");
    const fits = (given.len == 1 or has_default) and given[0].name == null;
    if (!fits) return body.fail(span, "wanted a key, and perhaps default: after it", .{});

    const key = try settled(body, given[0].value, map.from);
    const default = if (has_default) try settled(body, given[1].value, map.to) else null;
    const type_ = if (has_default) map.to else try body.checker.types.maybe(map.to);
    return body.expr(type_, .{ .entry = .{ .of = of, .key = key, .default = default } });
}

/// `shape as? Circle`. What is missing is no circle either.
fn asked(body: *Body, written: *const tree.Expr, type_: *const tree.Type, span: Span) Error!*const Expr {
    const value = try settled(body, written, null);
    if (value.type.is != .maybe) return askedOf(body, value, type_, span);

    const local = try hidden(body, value.type.is.maybe, span);
    local.part_of = value;
    return whenThere(body, value, local, try askedOf(body, try body.expr(local.type, .{ .local = local }), type_, span));
}

fn askedOf(body: *Body, of: *const Expr, type_: *const tree.Type, span: Span) Error!*const Expr {
    const to = try names.typeOf(body.checker, body.scope, type_);
    const may_be_others = of.type.is == .interface or of.type.is == .kind;
    if (!may_be_others) return body.fail(span, "{f} is always the same type", .{of.type});

    if (of.type.is == .kind) {
        const is_one = to.is == .thing and to.is.thing.kind == of.type.is.kind;
        if (!is_one) return body.fail(type_.span, "{f} is never {f}", .{ of.type, to });
        return body.expr(try body.checker.types.maybe(to), .{ .as = of });
    }
    const interface = of.type.is.interface;
    const can_be = to.is != .interface and try interfaces.follows(body.checker, to, interface);
    if (!can_be) return body.fail(type_.span, "{f} is never {f}", .{ of.type, to });
    _ = try interfaces.answer(body.checker, interface, to, body.scope, span);
    return body.expr(try body.checker.types.maybe(to), .{ .as = of });
}

fn minus(body: *Body, inside: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    return negative(body, try adapted(body, inside, wanted), inside.span);
}

pub fn negative(body: *Body, value: *const Expr, span: Span) Error!*const Expr {
    const number = value.type.number() orelse return body.fail(span, "wanted a number, found {f}", .{value.type});
    if (!number.signed) return body.fail(span, "{f} is never below zero", .{value.type});
    return switch (value.is) {
        .whole => |whole| body.expr(value.type, .{ .whole = -whole }),
        .decimal => |decimal| body.expr(value.type, .{ .decimal = -decimal }),
        else => body.expr(value.type, .{ .minus = value }),
    };
}

fn flip(body: *Body, inside: *const tree.Expr) Error!*const Expr {
    const value = try settled(body, inside, null);
    const is_whole = value.type.is == .number and value.type.is.number.whole;
    if (!is_whole) return body.fail(inside.span, "wanted a whole number, found {f}", .{value.type});
    return body.expr(value.type, .{ .flip = value });
}

fn tried(body: *Body, inside: *const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    const before = body.tries;
    var seen = false;
    body.tries = &seen;
    defer body.tries = before;

    const value = try unfailing(body, try raw(body, inside, wanted), span);
    return if (seen) value else body.fail(span, "nothing here may fail", .{});
}

fn chosen(body: *Body, condition: *const tree.Expr, yes: *const tree.Expr, no: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    const asks = try settled(body, condition, try body.plain(.boolean));
    if (wanted != null and body.insists) {
        const type_ = wanted.?;
        const first = try settled(body, yes, type_);
        return body.expr(type_, .{ .choice = .{ .condition = asks, .yes = first, .no = try settled(body, no, type_) } });
    }

    var first = try adapted(body, yes, wanted);
    var second = try adapted(body, no, wanted orelse first.type);
    const type_ = try commonType(body, first, second, no.span);
    first = try fit(body, first, type_, yes.span);
    second = try fit(body, second, type_, no.span);
    return body.expr(type_, .{ .choice = .{ .condition = asks, .yes = first, .no = second } });
}

/// What both can become. `null` and `5` are both `int?`.
pub fn commonType(body: *Body, first: *const Expr, second: *const Expr, span: Span) Error!*const Type {
    return try common(body, first, second, span) orelse body.fail(span, "wanted {f}, found {f}", .{ first.type, second.type });
}

fn common(body: *Body, first: *const Expr, second: *const Expr, span: Span) Error!?*const Type {
    const types = &body.checker.types;
    if (first.type.is == .never or first.type == second.type) return second.type;
    if (first.type.is == .null) return try types.maybe(second.type);
    if (second.type.is == .null) return try types.maybe(first.type);
    if (try tryFit(body, second, first.type, span) != null) return first.type;
    if (try tryFit(body, first, second.type, span) != null) return second.type;
    return commonParts(body, first, second, span);
}

/// `(0, 0.5)` and `(0.5, 0)` are both `(float, float)`.
fn commonParts(body: *Body, first: *const Expr, second: *const Expr, span: Span) Error!?*const Type {
    const are_written = first.is == .make and second.is == .make and first.type.is == .tuple and second.type.is == .tuple;
    if (!are_written or first.is.make.len != second.is.make.len) return null;

    const parts = try body.checker.arena.dupe(Type.Part, first.type.is.tuple);
    for (parts, first.is.make, second.is.make) |*part, one, other| part.type = try common(body, one, other, span) orelse return null;
    const type_ = try body.plain(.{ .tuple = parts });
    const both_fit = try tryFit(body, first, type_, span) != null and try tryFit(body, second, type_, span) != null;
    return if (both_fit) type_ else null;
}

/// `a ?? b`
fn orElse(body: *Body, of: *const tree.Expr, then: tree.Body, wanted: ?*const Type) Error!*const Expr {
    const value = try adapted(body, of, wanted);
    if (value.type.is != .maybe) return body.fail(of.span, "{f} is never missing", .{value.type});

    const present = value.type.is.maybe;
    const instead = try alternative(body, then, null, present, of.span);
    const still_missing = instead.value != null and (instead.value.?.type.is == .maybe or instead.value.?.type.is == .null);
    const type_ = if (still_missing) value.type else present;
    return body.expr(type_, .{ .missing = .{ .of = value, .then = try fitBlock(body, instead, type_, of.span) } });
}

/// `a catch mistake { ... }`
fn caught(body: *Body, failed: @FieldType(tree.Expr.Is, "failed"), wanted: ?*const Type, how: enum { used, dropped }) Error!*const Expr {
    const of = failed.of;
    const before = body.tries;
    body.tries = null;
    defer body.tries = before;
    const value = try raw(body, of, wanted);
    if (value.type.is != .fails) return body.fail(of.span, "this never fails", .{});
    body.tries = before;

    const fails = value.type.is.fails;
    const start = body.mark();
    defer body.leave(start);
    const mistake = if (failed.mistake) |written| try body.declare(written, fails.mistake orelse try interfaces.anyMistake(body.checker, body.scope, of.span), false) else null;
    const type_ = if (how == .used) fails.value else try body.plain(.nothing);
    const instead = try alternative(body, failed.then, type_, type_, of.span);
    return body.expr(type_, .{ .failed = .{ .of = value, .mistake = mistake, .then = instead } });
}

/// What happens instead: it leaves, or gives a value.
pub fn alternative(body: *Body, then: tree.Body, wanted: ?*const Type, like: ?*const Type, span: Span) Error!Block {
    switch (then) {
        .block => |list| {
            const block = try statements.block(body, list);
            const needs_value = like != null and like.?.is != .nothing;
            if (needs_value and !block.leaves) return body.fail(span, "what follows has to leave or give a value", .{});
            return block;
        },
        .value => |written| {
            const only_done = wanted != null and wanted.?.is == .nothing;
            const value = if (only_done)
                try done(body, written)
            else if (wanted) |type_|
                try settled(body, written, type_)
            else
                try adapted(body, written, like);
            return .{ .statements = &.{}, .value = value, .leaves = value.type.is == .never };
        },
    }
}

pub fn fitBlock(body: *Body, block: Block, type_: *const Type, span: Span) Error!Block {
    const value = block.value orelse return block;
    var fitting = block;
    fitting.value = try fit(body, value, type_, span);
    return fitting;
}

fn givenWanted(body: *Body, receives: []const tree.Name, inside: tree.Body, wanted: ?*const Type, span: Span) Error!*const Expr {
    const shown = if (wanted) |type_| type_.present() else null;
    if (shown == null or shown.?.is != .function) {
        if (receives.len > 0) return body.fail(span, "nothing here says what this function receives", .{});
        return innerFunction(body, .{ .inside = inside, .gives = null, .span = span });
    }
    const function = shown.?.is.function;
    const gives = if (body.insists) function.gives else null;
    return innerFunction(body, .{ .receives = receives, .types = function.receives, .inside = inside, .gives = gives, .helps = function.gives, .span = span });
}

/// Whoever wrote it says elsewhere what happens when it fails.
fn valueOrMistake(body: *Body, written: *const tree.Expr) Error!Block {
    return .{ .statements = &.{}, .value = try failing.handOn(body, try raw(body, written, null), written.span) };
}

pub const Inner = struct {
    receives: []const tree.Name = &.{},
    types: []const *const Type = &.{},
    inside: tree.Body,
    /// When this is missing, the body shows it.
    gives: ?*const Type,
    /// What it would be good to give then.
    helps: ?*const Type = null,
    is_contents: bool = false,
    is_lent: bool = false,
    /// What it gives may still be a mistake.
    may_fail: bool = false,
    span: Span,
};

/// `letter => letter != '"'`
pub fn innerFunction(body: *Body, written: Inner) Error!*const Expr {
    const receives = written.receives;
    const types = written.types;
    const span = written.span;
    if (receives.len != types.len) return body.fail(span, "wanted a function that receives {d}, found one that receives {d}", .{ types.len, receives.len });

    const first_change = body.checker.changes.items.len;
    const first_id = body.checker.newId();
    var outside = body.*;
    var inner: Body.Inner = .{ .first_local = body.mark(), .is_lent = written.is_lent, .outside = body.inner };
    var handed_on: failing.Failing = .{};
    const has_to_fail = written.gives != null and written.gives.?.is == .fails;
    // It may be checked twice to find its type, and then everything inside of it is as well.
    if (inner.depth() > 12) return body.fail(span, "this is a function inside of too many others", .{});

    body.inner = &inner;
    body.gives = written.gives;
    body.helps = written.helps;
    body.loops = 0;
    // `try wait (a(), b())` stands before both.
    if (!written.may_fail) body.tries = null;
    body.failing = if (written.is_lent and !has_to_fail) &handed_on else null;
    body.waited = null;
    body.stays = if (written.is_contents) "the contents of a call" else null;
    defer {
        outside.locals = body.locals;
        body.* = outside;
        body.leave(inner.first_local);
    }

    const locals = try body.checker.arena.alloc(*Local, receives.len);
    for (receives, types, locals) |name, type_, *local| local.* = try body.declare(name, type_, false);

    const block = switch (written.inside) {
        .value => |value| if (written.may_fail) try valueOrMistake(body, value) else try functions.valueBody(body, value),
        .block => |list| try statements.block(body, list),
    };
    const shown = body.gives orelse if (block.value) |value| value.type else try body.plain(.nothing);
    const value_type = written.gives orelse shown;
    const can_end_without = value_type.is != .nothing and !block.leaves and block.value == null;
    if (can_end_without) return body.fail(span, "this function can end without a value", .{});

    const found = if (handed_on.with) |with| try failing.typeOf(&body.checker.types, value_type, with) else value_type;
    const type_ = try body.plain(.{ .function = .{ .receives = types, .gives = found } });
    return body.expr(type_, .{ .function = .{
        .receives = locals,
        .body = block,
        .uses = inner.uses.items,
        .is_lent = written.is_lent,
        .says_failing = has_to_fail or handed_on.is_said,
        .changes = .{ .from = first_change, .to = body.checker.changes.items.len },
        .first_id = first_id,
    } });
}
