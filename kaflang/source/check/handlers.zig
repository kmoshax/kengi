//! `on`: what a thing does when something reaches it, and how something is sent there.
const std = @import("std");
const tree = @import("../tree.zig");
const calls = @import("calls.zig");
const changes = @import("changes.zig");
const close = @import("close.zig");
const code = @import("code.zig");
const constants = @import("constants.zig");
const functions = @import("functions.zig");
const kinds = @import("kinds.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const things = @import("things.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = code.Expr;
const Function = program.Function;
const Handler = program.Handler;
const Local = program.Local;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Thing = program.Thing;
const Type = @import("types.zig").Type;

/// Finds all handlers of a thing. Those of a state come first, so they win over those for every state.
pub fn ready(checker: *Checker, thing: *Thing) Error!void {
    if (thing.handlers_progress == .ready) return;
    if (!try @import("declarations.zig").begin(&thing.handlers_progress)) return;
    errdefer thing.handlers_progress = .broken;
    try things.ready(checker, thing);

    var search: Search = .{ .checker = checker, .thing = thing };
    var index: usize = 0;
    for (thing.declared.members) |*member| if (member.* == .state) {
        try search.addAll(member.state.members, index);
        index += 1;
    };
    try search.addAll(thing.declared.members, null);

    thing.handlers = search.found.items;
    try needAnswers(checker, thing);
    thing.handlers_progress = .ready;
}

const Search = struct {
    checker: *Checker,
    thing: *Thing,
    found: std.ArrayList(*Handler) = .empty,

    fn addAll(self: *Search, members: []const tree.Member, state: ?usize) Error!void {
        for (members) |*member| if (member.* == .handler) try self.add(&member.handler, state);
    }

    fn add(self: *Search, written: *const tree.Handler, state: ?usize) Error!void {
        const checker = self.checker;
        const scope = if (state) |index| things.inState(self.thing.scope, index) else self.thing.scope;
        const promise = promiseOf(self.thing, written.name.text);
        const receives = if (promise) |known| known.receives else try kinds.received(checker, scope, written.*);
        const gives = if (promise) |known| known.gives else try givenBy(checker, scope, written);

        const handler = try self.handlerCalled(written.name, scope, receives, gives);
        const answer: Handler.Answer = .{
            .function = try functions.functionOf(checker, .{ .handler = written }, scope, self.thing.type),
            .state = state,
            .wanted = try wantedValues(checker, scope, written, receives),
        };
        for (handler.answers.items) |earlier| if (takesAll(earlier, answer)) {
            return checker.fail(scope, written.name.span, "an on {s} before this one takes everything already", .{handler.name});
        };
        try handler.answers.append(checker.arena, answer);
    }

    /// All of the same name receive and give the same.
    fn handlerCalled(self: *Search, name: tree.Name, scope: Scope, receives: []const program.Field, gives: *const Type) Error!*Handler {
        for (self.found.items) |known| if (std.mem.eql(u8, known.name, name.text)) {
            if (!isSame(known, receives, gives)) {
                return self.checker.fail(scope, name.span, "every on {s} of a {s} receives and gives the same", .{ name.text, self.thing.name });
            }
            return known;
        };
        const new = try self.checker.new(Handler{ .name = name.text, .id = self.checker.newId(), .receives = receives, .gives = gives });
        try self.found.append(self.checker.arena, new);
        return new;
    }
};

fn isSame(known: *const Handler, receives: []const program.Field, gives: *const Type) bool {
    if (known.gives != gives or known.receives.len != receives.len) return false;
    for (known.receives, receives) |one, other| {
        if (one.type != other.type or !std.mem.eql(u8, one.name, other.name)) return false;
    }
    return true;
}

fn takesAll(earlier: Handler.Answer, later: Handler.Answer) bool {
    for (earlier.wanted) |wanted| if (wanted != null) return false;
    return earlier.state == null or earlier.state == later.state;
}

fn promiseOf(thing: *const Thing, name: []const u8) ?program.Kind.Promise {
    return thing.kind.promises[thing.kind.promiseIndex(name) orelse return null];
}

fn givenBy(checker: *Checker, scope: Scope, written: *const tree.Handler) Error!*const Type {
    return if (written.gives) |type_| names.typeOf(checker, scope, type_) else checker.types.of(.nothing);
}

/// `on key('q')` only runs for that key.
fn wantedValues(checker: *Checker, scope: Scope, written: *const tree.Handler, receives: []const program.Field) Error![]const ?*const Expr {
    const wanted = try checker.arena.alloc(?*const Expr, receives.len);
    @memset(wanted, null);
    for (written.receives, 0..) |field, i| {
        const value = field.value orelse continue;
        if (i >= receives.len) return checker.fail(scope, value.span, "this is one too many", .{});
        wanted[i] = try constants.inScope(checker, scope, value, receives[i].type);
    }
    return wanted;
}

/// Whoever waits for an answer gets one, whatever happens.
fn needAnswers(checker: *Checker, thing: *const Thing) Error!void {
    const name = thing.declared.name;
    for (thing.kind.promises) |promise| {
        const is_missing = promise.gives.is != .nothing and thing.handler(promise.name) == null;
        if (is_missing) return checker.fail(thing.scope, name.span, "every {s} answers {s}, so this needs an on {s}", .{ thing.kind.declared.name.text, promise.name, promise.name });
    }
    for (thing.handlers) |handler| {
        if (handler.gives.is == .nothing or alwaysAnswers(handler, thing.states())) continue;
        const span = handler.answers.items[0].function.declared.handler.name.span;
        return checker.fail(thing.scope, span, "somebody waits for what {s} gives, so there has to be one for every state and value", .{handler.name});
    }
}

fn alwaysAnswers(handler: *const Handler, states: ?*const program.Enum) bool {
    const everywhere: Handler.Answer = .{ .function = undefined, .state = null, .wanted = &.{} };
    if (isAnswered(handler, everywhere)) return true;

    const known = states orelse return false;
    for (0..known.cases.len) |index| {
        if (!isAnswered(handler, .{ .function = undefined, .state = index, .wanted = &.{} })) return false;
    }
    return true;
}

fn isAnswered(handler: *const Handler, asked: Handler.Answer) bool {
    for (handler.answers.items) |answer| if (takesAll(answer, asked)) return true;
    return false;
}

/// What the library gives has its types already, and only what is used is named.
pub fn readSignature(checker: *Checker, function: *Function, written: *const tree.Handler) Error!void {
    const thing = function.owner.?.is.thing;
    const promise = promiseOf(thing, written.name.text) orelse {
        const fields = try kinds.received(checker, function.scope, written.*);
        const receives = try checker.arena.alloc(Function.Received, fields.len);
        for (fields, written.receives, receives) |field, named, *to| to.* = .{ .local = try localOf(checker, named.name, field) };
        function.receives = receives;
        function.gives = try givenBy(checker, function.scope, written);
        return;
    };

    const kind = thing.kind.declared.name.text;
    if (written.gives) |gives| return checker.fail(function.scope, gives.span, "{s} says already what {s} gives", .{ kind, promise.name });
    for (written.receives) |field| if (field.value == null) {
        if (field.type) |type_| return checker.fail(function.scope, type_.span, "{s} says already which type this is", .{kind});
        if (!receivesNamed(promise, field.name.text)) {
            return checker.fail(function.scope, field.name.span, "{s} gives no {s} to {s}{f}", .{ kind, field.name.text, promise.name, close.among(field.name.text, promise.receives) });
        }
    };

    const receives = try checker.arena.alloc(Function.Received, promise.receives.len);
    for (promise.receives, receives) |field, *to| {
        const nobody: tree.Name = .{ .text = "", .span = written.name.span };
        const name = for (written.receives) |each| {
            if (each.value == null and std.mem.eql(u8, each.name.text, field.name)) break each.name;
        } else nobody;
        to.* = .{ .local = try localOf(checker, name, field) };
    }
    function.receives = receives;
    function.gives = promise.gives;
}

fn receivesNamed(promise: program.Kind.Promise, name: []const u8) bool {
    for (promise.receives) |field| if (std.mem.eql(u8, field.name, name)) return true;
    return false;
}

fn localOf(checker: *Checker, name: tree.Name, field: program.Field) Error!*Local {
    return checker.new(Local{ .name = name.text, .id = checker.newId(), .type = field.type, .span = name.span, .using = field.using });
}

/// `send printer.print(page)`. Without the thing, as in `send printer?.print(page)`, nothing is sent.
pub fn send(body: *Body, written: *const tree.Expr) Error!code.Statement {
    const reached = try reachedBy(body, written);
    try changes.needSend(body, written.span);
    const local = reached.local orelse {
        return .{ .send = try message(body, reached.to, reached.name, written.is.call.values, written.span) };
    };
    const inside: code.Statement = .{ .send = try message(body, try body.expr(local.type, .{ .local = local }), reached.name, written.is.call.values, written.span) };
    return .{ .choice = .{
        .condition = .{ .local = local, .value = reached.to },
        .then = .{ .statements = try body.checker.arena.dupe(code.Statement, &.{inside}) },
        .otherwise = .{ .statements = &.{} },
    } };
}

/// `wait bank.pay(amount)`, or anything else in which somebody waits. One `wait` is enough for everything after it.
pub fn wait(body: *Body, written: *const tree.Expr, wanted: ?*const Type, span: Span) Error!*const Expr {
    if (values.inBrackets(written)) |inside| return wait(body, inside, wanted, span);
    if (written.is == .tuple) return together(body, written.is.tuple.values, span);

    const around = body.waited;
    body.waited = body.checker.waits.items.len;
    defer body.waited = around;
    try body.checker.waits.append(body.checker.arena, .{ .scope = body.scope, .span = span });
    // Nobody knows what waits in something that is wrong.
    errdefer body.checker.waits.items[body.waited.?].is_needed = true;
    return values.raw(body, written, wanted);
}

/// The answer of a thing, which `wait` stays for.
pub fn answered(body: *Body, of: *const Expr, name: tree.Name, given: []const tree.Argument, span: Span) Error!*const Expr {
    const is_self = of.is == .local and body.function != null and of.is.local == body.function.?.self;
    if (is_self) return body.fail(span, "it would wait for itself, and never end", .{});

    try changes.needWait(body, span);
    const sent = try message(body, of, name, given, span);
    return body.expr(givesOf(sent), .{ .wait = sent });
}

/// `wait (a(), b())` asks all of them at once, and stays until the last one has answered.
fn together(body: *Body, parts: []const tree.Argument, span: Span) Error!*const Expr {
    const checker = body.checker;
    const asked = try checker.arena.alloc(*const Expr, parts.len);
    const inside = try checker.arena.alloc(changes.Contents.Inside, parts.len);
    const types = try checker.arena.alloc(*const Type, parts.len);
    for (parts, asked, inside, types) |part, *function, *its, *type_| {
        const waiting = try checker.new(tree.Expr{ .span = part.value.span, .is = .{ .wait = part.value } });
        const found = try values.innerFunction(body, .{ .inside = .{ .value = waiting }, .gives = null, .is_lent = true, .may_fail = true, .span = part.value.span });
        its.* = .{ .changes = found.is.function.changes, .first_id = found.is.function.first_id };
        function.* = found;
        type_.* = found.type.is.function.gives;
    }
    try checker.together.append(checker.arena, .{ .by = body.function, .parts = inside });
    return body.expr(try allOf(body, parts, types, span), .{ .together = asked });
}

/// A tuple of what they give, unless that is nothing. It fails when one of them does.
fn allOf(body: *Body, parts: []const tree.Argument, types: []const *const Type, span: Span) Error!*const Type {
    const given = try body.checker.arena.alloc(Type.Part, parts.len);
    var mistake: ?*const Type = null;
    var may_fail = false;
    var nothing_count: usize = 0;
    for (parts, types, given) |part, type_, *to| {
        const value = if (type_.is == .fails) type_.is.fails.value else type_;
        if (value.is == .nothing) nothing_count += 1;
        to.* = .{ .name = if (part.name) |name| name.text else null, .type = value };
        if (type_.is != .fails) continue;

        const is_same = !may_fail or mistake == type_.is.fails.mistake;
        if (!is_same) return body.fail(span, "all of these have to fail with the same mistakes", .{});
        mistake = type_.is.fails.mistake;
        may_fail = true;
    }
    const is_mixed = nothing_count > 0 and nothing_count < parts.len;
    if (is_mixed) return body.fail(span, "some of these give nothing, so they cannot stand beside those that do", .{});
    const all = try body.plain(if (nothing_count > 0) .nothing else .{ .tuple = given });
    return if (may_fail) body.plain(.{ .fails = .{ .value = all, .mistake = mistake } }) else all;
}

fn givesOf(sent: code.Message) *const Type {
    return switch (sent.handler) {
        .own => |handler| handler.gives,
        .promise => |index| sent.to.type.is.kind.promises[index].gives,
    };
}

const Reached = struct {
    to: *const Expr,
    /// Filled when `to` is there.
    local: ?*Local,
    name: tree.Name,
};

fn reachedBy(body: *Body, written: *const tree.Expr) Error!Reached {
    const of = written.is.call.of;
    if (of.is != .member) return body.fail(of.span, "say whom this reaches, such as printer.print(page)", .{});
    const member = of.is.member;

    const to = try values.settled(body, member.of, null);
    if (!member.maybe) {
        if (to.type.is == .maybe) return body.fail(member.name.span, "{f} may be missing. Write ?.{s}", .{ to.type, member.name.text });
        return .{ .to = to, .local = null, .name = member.name };
    }
    if (to.type.is != .maybe) return body.fail(member.of.span, "{f} is never missing", .{to.type});
    const local = try values.hidden(body, to.type.is.maybe, member.of.span);
    local.part_of = to;
    return .{ .to = to, .local = local, .name = member.name };
}

fn message(body: *Body, to: *const Expr, name: tree.Name, given: []const tree.Argument, span: Span) Error!code.Message {
    switch (to.type.is) {
        .thing => |thing| {
            try ready(body.checker, thing);
            const handler = thing.handler(name.text) orelse
                return body.fail(name.span, "{f} has no on {s}{f}", .{ to.type, name.text, close.among(name.text, thing.handlers) });
            const filled = try calls.fields(body, handler.receives, given, span);
            return .{ .to = to, .handler = .{ .own = handler }, .values = filled.values };
        },
        .kind => |kind| {
            try kinds.ready(body.checker, kind);
            const index = kind.promiseIndex(name.text) orelse
                return body.fail(name.span, "{f} has no on {s}{f}", .{ to.type, name.text, close.among(name.text, kind.promises) });
            const filled = try calls.fields(body, kind.promises[index].receives, given, span);
            return .{ .to = to, .handler = .{ .promise = index }, .values = filled.values };
        },
        else => return body.fail(name.span, "{f} is no thing, so nothing can be sent there. Call its functions instead", .{to.type}),
    }
}
