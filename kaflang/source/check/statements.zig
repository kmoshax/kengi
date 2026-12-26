//! What functions do, line by line.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const code = @import("code.zig");
const fit = @import("fit.zig").fit;
const handlers = @import("handlers.zig");
const inside_ = @import("inside.zig");
const interfaces = @import("interfaces.zig");
const names = @import("names.zig");
const nested = @import("nested.zig");
const operators = @import("operators.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = code.Expr;
const Local = @import("program.zig").Local;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const Way = @import("ways.zig").Way;

pub fn block(body: *Body, written: []const tree.Statement) Error!code.Block {
    const start = body.mark();
    const known = body.unknown.items.len;
    defer {
        body.leave(start);
        body.unknown.shrinkRetainingCapacity(known);
    }

    var list: std.ArrayList(code.Statement) = .empty;
    var leaves = false;
    var is_good = true;
    for (written) |*each| {
        if (leaves and each.is != .function) return body.fail(each.span, "nothing gets here", .{});

        const before = body.*;
        const found = lineOf(body, each) catch |why| {
            if (why != error.Mistake) return why;
            // Those that follow may have others, and all of them show at once.
            is_good = false;
            try body.goOn(before, namesOf(each));
            continue;
        } orelse continue;
        leaves = alwaysLeaves(found);
        try list.append(body.checker.arena, found);
    }
    return if (is_good) .{ .statements = list.items, .leaves = leaves } else error.Mistake;
}

/// A function is no statement. It is there for the others.
fn lineOf(body: *Body, written: *const tree.Statement) Error!?code.Statement {
    if (written.is != .function) return try statement(body, written.*);
    try nested.declare(body, &written.is.function);
    return null;
}

fn namesOf(written: *const tree.Statement) []const tree.Name {
    return switch (written.is) {
        .variable => |variable| variable.names,
        .function => |*function| (&function.name)[0..1],
        else => &.{},
    };
}

fn alwaysLeaves(statement_: code.Statement) bool {
    return switch (statement_) {
        .leave => true,
        .do => |value| value.type.is == .never,
        .choice => |choice| choice.then.leaves and choice.otherwise.leaves,
        .repeat => |repeat| isForever(repeat.condition) and !hasBreak(repeat.body),
        else => false,
    };
}

fn isForever(condition: code.Condition) bool {
    return condition.value.is == .boolean and condition.value.is.boolean;
}

/// A `break` of this loop, and not of one inside it.
fn hasBreak(inside: code.Block) bool {
    var breaks: Breaks = .{};
    try breaks.block(inside);
    return breaks.found;
}

const Breaks = struct {
    found: bool = false,

    pub fn value(self: *Breaks, other: *const Expr) error{}!void {
        if (other.is == .leave and other.is.leave == .@"break") self.found = true;
        try inside_.ofValue(other, self);
    }

    pub fn block(self: *Breaks, other: code.Block) error{}!void {
        try inside_.ofBlock(other, self);
    }

    pub fn statement(self: *Breaks, other: code.Statement) error{}!void {
        switch (other) {
            .leave => |leave| if (leave == .@"break") {
                self.found = true;
            },
            .repeat, .count, .each => return,
            else => {},
        }
        try inside_.ofStatement(other, self);
    }
};

fn statement(body: *Body, written: tree.Statement) Error!code.Statement {
    body.at = written.span.from;
    return switch (written.is) {
        .variable => |variable| makeVariable(body, variable),
        .choice => |choice| makeChoice(body, choice),
        .repeat => |repeat| makeWhile(body, repeat),
        .loop => |loop| makeFor(body, loop),
        .leave => |leave| .{ .leave = try leaving(body, leave, written.span) },
        .later => |value| .{ .later = try atTheEnd(body, value) },
        .do => |value| .{ .do = try values.done(body, value) },
        .change => |change| makeChange(body, change, written.span),
        .function => unreachable,
        .send => |call| handlers.send(body, call),
        .handler => body.fail(written.span, "only a thing has something that is reached from outside", .{}),
    };
}

fn atTheEnd(body: *Body, value: *const tree.Expr) Error!*const Expr {
    const stays = body.stays;
    const failing = body.failing;
    const loops = body.loops;
    defer {
        body.stays = stays;
        body.failing = failing;
        body.loops = loops;
    }
    body.stays = "what happens at the end";
    body.failing = null;
    body.loops = 0;
    return values.done(body, value);
}

fn makeVariable(body: *Body, variable: tree.Variable) Error!code.Statement {
    const wanted = if (variable.type) |type_| try names.typeOf(body.checker, body.scope, type_) else null;
    const value = try values.settled(body, variable.value, wanted);
    switch (value.type.is) {
        .nothing => return body.fail(variable.value.span, "this gives nothing", .{}),
        .null => return body.fail(variable.value.span, "say what may be missing here, such as let a: int? = null", .{}),
        else => {},
    }

    return apartInto(body, variable.names, value, variable.changes, variable.value.span);
}

/// `let name, age = split(line)`
fn apartInto(body: *Body, written: []const tree.Name, value: *const Expr, can_change: bool, span: Span) Error!code.Statement {
    const locals = try body.checker.arena.alloc(*Local, written.len);
    for (locals, written, 0..) |*local, name, i| {
        const type_ = if (locals.len == 1) value.type else try partOf(body, value.type, i, locals.len, span);
        local.* = try body.declare(name, type_, can_change);
        local.*.owned = true;
    }
    return .{ .local = .{ .locals = locals, .value = value } };
}

fn partOf(body: *Body, type_: *const Type, index: usize, count: usize, span: Span) Error!*const Type {
    if (type_.is != .tuple) return body.fail(span, "{f} is one value, not {d}", .{ type_, count });
    const parts = type_.is.tuple;
    if (parts.len != count) return body.fail(span, "{f} has {d} parts, not {d}", .{ type_, parts.len, count });
    return parts[index].type;
}

const Asked = struct {
    is: code.Condition,
    /// `if let far, way = ...` takes the tuple apart as soon as it is there.
    apart: ?code.Statement = null,

    fn first(self: Asked, body: *Body, inside: code.Block) Error!code.Block {
        const apart = self.apart orelse return inside;
        const all = try std.mem.concat(body.checker.arena, code.Statement, &.{ &.{apart}, inside.statements });
        return .{ .statements = all, .leaves = inside.leaves };
    }
};

fn answer(body: *Body, written: *const tree.Expr) Error!*const Expr {
    const boolean = try body.plain(.boolean);
    const value = try values.gladly(body, written, boolean);
    if (value.type.is == .maybe and value.type.is.maybe != boolean) {
        return body.fail(written.span, "{f} is no answer. Ask whether it is there, as in user != null, or if let there = user", .{value.type});
    }
    return fit(body, value, boolean, written.span);
}

/// The names of `if let` live until `leave`, which the caller calls.
fn conditionOf(body: *Body, written: tree.Condition) Error!Asked {
    if (written.names.len == 0) return .{ .is = .{ .value = try answer(body, written.value) } };

    const value = try values.settled(body, written.value, null);
    if (value.type.is != .maybe) return body.fail(written.value.span, "{f} is never missing", .{value.type});
    const there = value.type.is.maybe;
    if (written.lent) return .{ .is = .{ .local = try lentPart(body, written, value, there), .value = value } };
    if (written.names.len == 1) return .{ .is = .{ .local = try body.declare(written.names[0], there, false), .value = value } };

    const whole = try values.hidden(body, there, written.value.span);
    const from = try body.expr(there, .{ .local = whole });
    return .{ .is = .{ .local = whole, .value = value }, .apart = try apartInto(body, written.names, from, false, written.value.span) };
}

fn makeChoice(body: *Body, choice: tree.If) Error!code.Statement {
    const start = body.mark();
    defer body.leave(start);
    const asked = try conditionOf(body, choice.condition);
    const watch = changes.watch(body);
    const then = try asked.first(body, try block(body, choice.then));
    if (asked.is.local) |local| try watch.end(body, asked.is.value, &.{local});
    body.leave(start);
    return .{ .choice = .{ .condition = asked.is, .then = then, .otherwise = try block(body, choice.otherwise) } };
}

fn makeWhile(body: *Body, repeat: tree.While) Error!code.Statement {
    const start = body.mark();
    defer body.leave(start);
    const asked = try conditionOf(body, repeat.condition);
    const watch = changes.watch(body);
    const inside = try asked.first(body, try loopBody(body, repeat.body));
    if (asked.is.local) |local| try watch.end(body, asked.is.value, &.{local});
    return .{ .repeat = .{ .condition = asked.is, .body = inside } };
}

/// `if let &user = users[id]`
fn lentPart(body: *Body, written: tree.Condition, whole: *const Expr, type_: *const Type) Error!*Local {
    if (written.names.len > 1) return body.fail(written.names[1].span, "only one can be lent here", .{});
    try changes.need(body, whole, body.checker.newId(), null, written.value.span);
    const local = try body.declare(written.names[0], type_, false);
    local.lent = true;
    return local;
}

fn loopBody(body: *Body, written: []const tree.Statement) Error!code.Block {
    body.loops += 1;
    defer body.loops -= 1;
    return block(body, written);
}

fn makeFor(body: *Body, loop: tree.For) Error!code.Statement {
    const of = try values.settled(body, loop.of, null);
    const start = body.mark();
    defer body.leave(start);

    const items = try itemTypes(body, of.type, loop);
    const locals = try body.checker.arena.alloc(*Local, loop.names.len);
    for (locals, loop.names, items) |*local, name, type_| {
        local.* = try body.declare(name, type_, false);
        local.*.lent = loop.lent;
    }

    if (loop.lent) {
        if (of.type.is != .list and of.type.is != .array) return body.fail(loop.of.span, "{f} cannot lend what is in it", .{of.type});
        try changes.need(body, of, body.checker.newId(), null, loop.of.span);
    }
    const watch = changes.watch(body);
    const inside = try loopBody(body, loop.body);
    try watch.end(body, of, locals);
    if (of.is == .range) return .{ .count = .{ .local = locals[0], .range = of.is.range, .body = inside } };
    return .{ .each = .{ .locals = locals, .of = of, .lent = loop.lent, .body = inside } };
}

/// One type for each name of the loop.
fn itemTypes(body: *Body, type_: *const Type, loop: tree.For) Error![]const *const Type {
    const count = loop.names.len;
    const item = switch (type_.is) {
        .range, .list => |item| item,
        .array => |array| blk: {
            const cases = array.cases orelse break :blk array.of;
            if (loop.lent and count == 1) break :blk array.of;
            if (loop.lent) return body.fail(loop.of.span, "only what is in it can be lent: for &value in", .{});
            if (count != 2) return body.fail(loop.of.span, "this has two names in a loop: for case, value in. With .values it is one", .{});
            return body.checker.arena.dupe(*const Type, &.{ cases, array.of });
        },
        .map => |map| {
            if (count != 2) return body.fail(loop.of.span, "a map has two names in a loop: for key, value in. With .keys or .values it is one", .{});
            return body.checker.arena.dupe(*const Type, &.{ map.from, map.to });
        },
        .text => return body.fail(loop.of.span, "write .letters or .bytes to say what is meant", .{}),
        else => return body.fail(loop.of.span, "{f} has nothing to go through", .{type_}),
    };
    if (count > 1 and item.is != .tuple) return body.fail(loop.of.span, "each of these is one {f}. Whoever needs their places says for i in 0..<list.count", .{item});
    const found = try body.checker.arena.alloc(*const Type, count);
    for (found, 0..) |*to, i| to.* = if (count == 1) item else try partOf(body, item, i, count, loop.of.span);
    return found;
}

pub fn leaving(body: *Body, written: tree.Leave, span: Span) Error!code.Leave {
    const is_in_loop = body.loops > 0 and (written.how == .@"break" or written.how == .@"continue");
    const is_handed_on = written.how == .fail and body.failing != null;
    if (body.stays) |stays| if (!is_in_loop and !is_handed_on) return body.fail(span, "{s} cannot leave", .{stays});
    switch (written.how) {
        .@"break", .@"continue" => {
            if (!is_in_loop) return body.fail(span, "there is no loop here", .{});
            return if (written.how == .@"break") .@"break" else .@"continue";
        },
        .@"return" => return .{ .@"return" = try returned(body, written.value, span) },
        .fail => {
            if (body.failing) |handed_on| {
                try handed_on.fails(body, span);
                return .{ .fail = try mistake(body, written.value.?, try interfaces.anyMistake(body.checker, body.scope, span)) };
            }
            const gives = body.gives orelse return body.fail(span, "say what this function gives", .{});
            if (gives.is != .fails) return body.fail(span, "only a function that gives {f}! can fail", .{gives});
            const wanted = gives.is.fails.mistake orelse try interfaces.anyMistake(body.checker, body.scope, span);
            return .{ .fail = try mistake(body, written.value.?, wanted) };
        },
    }
}

fn mistake(body: *Body, written: *const tree.Expr, wanted: *const Type) Error!*const Expr {
    const is_only_text = written.is == .text and wanted.is == .interface;
    if (is_only_text) return body.fail(written.span, "a text says only what happened. Write fail Failure(...) around it", .{});
    return values.settled(body, written, wanted);
}

fn returned(body: *Body, value: ?*const tree.Expr, span: Span) Error!?*const Expr {
    const wanted = body.valueWanted() orelse {
        // The first return of a function without a type shows what it gives.
        const found = if (value) |written| try values.gladly(body, written, body.helps) else null;
        body.gives = if (found) |known| known.type else try body.plain(.nothing);
        return found;
    };
    if (wanted.is == .never) return body.fail(span, "this function never comes back, so there is no return", .{});
    const gives_nothing = wanted.is == .nothing;
    const written = value orelse {
        if (!gives_nothing) return body.fail(span, "wanted {f} after return", .{wanted});
        return null;
    };
    if (gives_nothing) return body.fail(written.span, "this function gives nothing", .{});
    return try values.settled(body, written, wanted);
}

/// `user?.name = "Mona"` does nothing when there is no user.
fn changeWhenThere(body: *Body, change: tree.Change, span: Span) Error!code.Statement {
    var way: Way = .{};
    const place = try way.memberOf(body, change.to[0].is.member);
    const changed = try changeOne(body, place, change, span);
    return way.statement(body, changed);
}

fn makeChange(body: *Body, change: tree.Change, span: Span) Error!code.Statement {
    const may_be_missing = change.to.len == 1 and change.to[0].is == .member and change.to[0].is.member.maybe;
    if (may_be_missing) return changeWhenThere(body, change, span);

    if (change.to.len > 1) return changeSeveral(body, change, span);
    if (isNobody(change.to[0])) return body.fail(span, "nobody has to say that a value is not needed. Leave out _ =", .{});
    return changeOne(body, try values.settled(body, change.to[0], null), change, span);
}

fn changeOne(body: *Body, to: *const Expr, change: tree.Change, span: Span) Error!code.Statement {
    try changes.need(body, to, body.checker.newId(), null, change.to[0].span);
    const places = try body.checker.arena.dupe(code.Place, &.{to});
    const operator = change.with orelse {
        return .{ .change = .{ .to = places, .value = try values.settled(body, change.value, to.type) } };
    };
    const before = try body.expr(to.type, .before);
    const value = try operators.withLeft(body, operator, before, change.to[0].span, change.value, span);
    return .{ .change = .{ .to = places, .value = try fit(body, value, to.type, span) } };
}

/// `a, b = b, a`, and `place, _ = slide()`
fn changeSeveral(body: *Body, change: tree.Change, span: Span) Error!code.Statement {
    if (change.with != null) return body.fail(span, "only = can change several at once", .{});

    const to = try body.checker.arena.alloc(code.Place, change.to.len);
    for (change.to, to) |written, *place| {
        place.* = if (isNobody(written)) null else try values.settled(body, written, null);
    }
    for (change.to, to) |written, place| if (place) |known| try changes.need(body, known, body.checker.newId(), null, written.span);

    const needs_all = std.mem.indexOfScalar(code.Place, to, null) == null;
    const given = if (needs_all) null else try values.settled(body, change.value, null);
    const parts = try body.checker.arena.alloc(Type.Part, to.len);
    for (to, parts, 0..) |place, *part, i| {
        const type_ = if (place) |known| known.type else try partOf(body, given.?.type, i, to.len, change.value.span);
        part.* = .{ .name = null, .type = type_ };
    }
    const wanted = try body.plain(.{ .tuple = parts });
    const value = if (given) |known| try fit(body, known, wanted, change.value.span) else try values.settled(body, change.value, wanted);
    return .{ .change = .{ .to = to, .value = value } };
}

fn isNobody(written: *const tree.Expr) bool {
    return written.is == .name and std.mem.eql(u8, written.is.name.text, "_");
}
