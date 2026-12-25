//! What every thing of a kind has. A thing may answer it in its own way, and otherwise the kind does.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const functions = @import("functions.zig");
const members = @import("members.zig");
const program = @import("program.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Function = program.Function;
const Kind = program.Kind;
const Local = program.Local;
const Span = @import("../source.zig").Span;
const Thing = program.Thing;
const tryFit = @import("fit.zig").tryFit;

/// Finds an answer of the thing for everything that its kind offers.
pub fn answer(checker: *Checker, thing: *Thing) Error!void {
    const offers = thing.kind.offers;
    const answers = try checker.arena.alloc(?*Function, offers.len);
    for (offers, answers) |offer, *to| to.* = try answerOf(checker, thing, offer);
    thing.answers = answers;
}

fn answerOf(checker: *Checker, thing: *Thing, offer: Kind.Offer) Error!?*Function {
    const span = thing.declared.name.span;
    const word = thing.kind.declared.name.text;
    const found = (try members.find(checker, thing.type, offer.name)).?;
    if (found == .offer) {
        if (offer.usual != null) return null;
        return checker.fail(thing.scope, span, "every {s} has a {s}, so {s} needs one", .{ word, offer.name, thing.name });
    }

    if (found == .member) try needSameNames(checker, thing, offer, found.member);
    const function = try own(checker, thing, offer);
    var body = try functions.enter(checker, function);
    const answered = try values.settled(&body, function.declared.function.body.?.value, null);
    const fitting = try tryFit(&body, answered, offer.promise.gives, span) orelse
        return checker.fail(thing.scope, span, "the {s} of every {s} is {f}, and here it is {f}", .{ offer.name, word, offer.promise.gives, answered.type });
    function.body = .{ .statements = &.{}, .value = fitting };
    return function;
}

fn needSameNames(checker: *Checker, thing: *const Thing, offer: Kind.Offer, member: members.Found.Member) Error!void {
    if (offer.promise.is_value or member.declared != .function) return;
    const wanted = offer.promise.declared.function.receives;
    const written = member.declared.function;
    for (wanted, 0..) |field, i| {
        const is_there = i < written.receives.len and std.mem.eql(u8, written.receives[i].name.text, field.name.text);
        if (is_there) continue;
        return checker.fail(thing.scope, written.name.span, "the {s} of every {s} receives {s} here", .{ offer.name, thing.kind.declared.name.text, field.name.text });
    }
}

/// A function that nobody wrote: it asks the thing itself.
fn own(checker: *Checker, thing: *Thing, offer: Kind.Offer) Error!*Function {
    const name: tree.Name = .{ .text = offer.name, .span = thing.declared.name.span };
    const written: []const tree.Field = if (offer.promise.is_value) &.{} else offer.promise.declared.function.receives;
    const receives = try checker.arena.alloc(Function.Received, written.len);
    for (written, offer.promise.receives, receives) |field, type_, *to| {
        const local = try checker.new(Local{ .name = field.name.text, .id = checker.newId(), .type = type_, .span = name.span });
        to.* = .{ .local = local };
    }

    const function = try checker.new(Function{
        .name = offer.name,
        .id = checker.newId(),
        .declared = .{ .function = try checker.new(tree.Function{
            .name = name,
            .generics = &.{},
            .receives = written,
            .gives = null,
            .body = .{ .value = try asking(checker, name, written, offer.promise.is_value) },
        }) },
        .scope = thing.scope,
        .progress = .ready,
        .owner = thing.type,
        .self = try checker.new(Local{ .name = "self", .id = checker.newId(), .type = thing.type, .span = name.span, .lent = true }),
        .receives = receives,
        .gives = offer.promise.gives,
    });
    try checker.program.functions.append(checker.arena, function);
    return function;
}

/// `self.name`, or `self.name(one: one, two: two)`
fn asking(checker: *Checker, name: tree.Name, receives: []const tree.Field, is_value: bool) Error!*const tree.Expr {
    const self = try checker.new(tree.Expr{ .span = name.span, .is = .self });
    const member = try checker.new(tree.Expr{
        .span = name.span,
        .is = .{ .member = .{ .of = self, .name = name, .types = &.{}, .maybe = false } },
    });
    if (is_value) return member;

    const given = try checker.arena.alloc(tree.Argument, receives.len);
    for (receives, given) |field, *argument| {
        const received = try checker.new(tree.Expr{ .span = name.span, .is = .{ .name = .{ .text = field.name.text, .types = &.{} } } });
        argument.* = .{ .name = .{ .text = field.name.text, .span = name.span }, .value = received };
    }
    return checker.new(tree.Expr{ .span = name.span, .is = .{ .call = .{ .of = member, .values = given, .contents = null } } });
}

pub fn kindOf(of: *const Expr) *Kind {
    return if (of.type.is == .kind) of.type.is.kind else of.type.is.thing.kind;
}

/// Only the kind knows how to ask.
pub fn asKind(body: *Body, of: *const Expr) Error!*const Expr {
    return if (of.type.is == .kind) of else body.expr(kindOf(of).type, .{ .convert = of });
}

pub fn value(body: *Body, of: *const Expr, index: usize, span: Span) Error!*const Expr {
    const offer = kindOf(of).offers[index];
    if (!offer.promise.is_value) return body.fail(span, "{s} is a function, so it has brackets", .{offer.name});

    const any = try asKind(body, of);
    if (offer.isNative()) return body.expr(offer.promise.gives, .{ .call = .{ .function = offer.usual.?, .self = any, .values = &.{} } });

    try changes.needAsk(body, any, index, span);
    return body.expr(offer.promise.gives, .{ .ask = .{ .of = any, .promise = index, .values = &.{} } });
}
