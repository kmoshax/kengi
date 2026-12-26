//! What may change. Whether a function changes the value it is called on shows in its body,
//! so this is only decided when all bodies are known.
const std = @import("std");
const program = @import("program.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Block = @import("code.zig").Block;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Function = program.Function;
const Local = program.Local;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const together = @import("together.zig");
const waits = @import("waits.zig");

/// Somebody changes a place, or calls a function on it that may do so.
pub const Needed = struct {
    /// Missing when somebody waits or sends. Others are at work meanwhile, and may change whatever things hold.
    place: ?*const Expr,
    is_send: bool = false,
    /// Or when this is done by whoever gave their contents to this function.
    is_contents: bool = false,
    /// The same number for everything that one call lends.
    call: usize,
    /// Missing when the place is changed for sure.
    called: ?*const Function,
    /// Somebody answers this, and nobody knows who.
    asked: ?Asked = null,
    /// The number of the `wait` that stands before it.
    mark: ?usize = null,
    /// The function is not called here, but handed to somebody.
    is_handed: bool = false,
    /// This runs whenever somebody else likes.
    is_kept: bool = false,
    /// The place belongs to the function around this one, which gave away a copy.
    outside: bool,
    /// It changes because this part of it does.
    part: ?*const Local = null,
    by: ?*Function,
    scope: Scope,
    span: Span,

    pub fn happens(self: Needed) bool {
        if (self.is_handed) return false;
        if (self.place == null) return self.is_contents or self.mayWait() or self.maySend();
        const function = self.called orelse return true;
        return function.changes_self;
    }

    pub fn mayWait(self: Needed) bool {
        if (self.asked) |asked| return asked.does(.waits);
        return if (self.called) |function| function.waits else !self.is_send and !self.is_contents;
    }

    /// There is a mistake in what is called, or in what that calls.
    pub fn isUnsure(self: Needed) bool {
        const function = self.called orelse return false;
        const is_broken = function.body == null and !function.native;
        return is_broken or function.is_unsure;
    }

    fn maySend(self: Needed) bool {
        if (self.asked) |asked| return asked.does(.sends);
        return if (self.called) |function| function.sends else self.is_send;
    }

    /// Nobody else works before the function has ended in which this stands.
    fn isLater(self: Needed) bool {
        return self.place == null and !self.is_contents and !self.mayWait() and isAtWork(self.by);
    }
};

/// What an interface or a kind promises, and nobody knows who keeps it.
pub const Asked = struct {
    of: *const Type,
    promise: usize,

    /// Whether any of them does this.
    pub fn does(self: Asked, comptime what: enum { waits, sends }) bool {
        switch (self.of.is) {
            .interface => |interface| for (interface.answers.items) |answer| {
                const part = answer.parts[self.promise];
                if (part == .function and @field(part.function, @tagName(what))) return true;
            },
            .kind => |kind| for (kind.things.items) |thing| {
                if (thing.answers.len == 0) continue;
                const function = thing.answers[self.promise] orelse kind.offers[self.promise].usual.?;
                if (@field(function, @tagName(what))) return true;
            },
            else => unreachable,
        }
        return false;
    }
};

/// Whether a handler runs, or something that only handlers call. A thing changes nowhere else.
pub fn isAtWork(by: ?*const Function) bool {
    const function = by orelse return false;
    if (function.declared == .handler) return true;
    return function.changes_self and function.self.?.type.is == .thing;
}

pub fn need(body: *Body, place: *const Expr, call: usize, called: ?*const Function, span: Span) Error!void {
    return needThrough(body, null, place, call, called, span);
}

fn needThrough(body: *Body, part: ?*const Local, place: *const Expr, call: usize, called: ?*const Function, span: Span) Error!void {
    try body.checker.changes.append(body.checker.arena, .{
        .place = place,
        .call = call,
        .called = called,
        .outside = isOutside(body, place),
        .part = part,
        .by = body.function,
        .scope = body.scope,
        .span = span,
    });

    const root = rootOf(place) orelse return;
    const is_part = root.isUnnamed() and root.part_of != null and !root.type.isThing();
    if (is_part) try needThrough(body, root, root.part_of.?, call, called, span);
}

/// `wait` stands here.
pub fn needWait(body: *Body, span: Span) Error!void {
    return needOthers(body, .{}, span);
}

/// `send` or `remove()` stands here.
pub fn needSend(body: *Body, span: Span) Error!void {
    return needOthers(body, .{ .is_send = true }, span);
}

/// A function that was lent to this one is called here, or lent on.
pub fn needContents(body: *Body, span: Span) Error!void {
    return needOthers(body, .{ .is_contents = true }, span);
}

/// Somewhere in this function there may be a `wait` or a `send`.
pub fn needCall(body: *Body, function: *const Function, span: Span) Error!void {
    if (function.native and !function.waits) return;
    return needOthers(body, .{ .called = function }, span);
}

/// The same for whoever answers.
pub fn needAsk(body: *Body, of: *const Expr, promise: usize, span: Span) Error!void {
    return needOthers(body, .{ .asked = .{ .of = of.type, .promise = promise } }, span);
}

/// Whoever is handed this function does not expect that it waits.
pub fn needNoWait(body: *Body, function: *const Function, span: Span) Error!void {
    return needOthers(body, .{ .called = function, .is_handed = true }, span);
}

/// Somebody made this function, and nobody knows here what it does.
pub fn needAnyCall(body: *Body, span: Span) Error!void {
    return needOthers(body, .{ .is_send = true }, span);
}

const Others = struct {
    called: ?*const Function = null,
    asked: ?Asked = null,
    is_send: bool = false,
    is_contents: bool = false,
    is_handed: bool = false,
};

fn needOthers(body: *Body, others: Others, span: Span) Error!void {
    try body.checker.changes.append(body.checker.arena, .{
        .place = null,
        .is_send = others.is_send,
        .is_contents = others.is_contents,
        .call = body.checker.newId(),
        .called = others.called,
        .asked = others.asked,
        .mark = body.waited,
        .is_handed = others.is_handed,
        .is_kept = body.isKept(),
        .outside = false,
        .by = body.function,
        .scope = body.scope,
        .span = span,
    });
}

fn isOutside(body: *const Body, place: *const Expr) bool {
    const local = rootOf(place) orelse return false;
    return (local.outside and !local.lent) or body.isCopied(local);
}

/// Something has a name of its own while the place that it is in may change.
pub const Watched = struct { place: *const Expr, locals: []const *Local, scope: Scope, from: usize, to: usize };

pub const Watch = struct {
    from: usize,

    pub fn end(self: Watch, body: *Body, place: *const Expr, locals: []const *Local) Error!void {
        const kept = try body.checker.arena.dupe(*Local, locals);
        for (kept) |local| local.part_of = place;
        try body.checker.watched.append(body.checker.arena, .{
            .place = place,
            .locals = kept,
            .scope = body.scope,
            .from = self.from,
            .to = body.checker.changes.items.len,
        });
    }
};

pub fn watch(body: *const Body) Watch {
    return .{ .from = body.checker.changes.items.len };
}

/// The changes from one number to another.
pub const Some = struct {
    from: usize,
    to: usize,

    pub fn of(self: Some, checker: *const Checker) []const Needed {
        return checker.changes.items[self.from..self.to];
    }
};

/// A function that is lent to a call, and runs while that does.
pub const Contents = struct {
    function: *const Function,
    by: ?*Function,
    call: usize,
    in_call: Some,
    /// Missing when it was lent to the function around it as well.
    written_here: ?Inside,

    /// Whatever has a name in there has a larger number than `first_id`.
    pub const Inside = struct { changes: Some, first_id: usize };
};

pub fn checkAll(checker: *Checker) error{OutOfMemory}!void {
    findWhatFunctionsDo(checker);
    lendUnnamed(checker);
    together.findWhoRunsAtOnce(checker);
    for (checker.watched.items) |watched| try checkWatched(checker, watched);
    for (checker.changes.items, 0..) |needed, i| if (needed.place != null and needed.happens()) {
        try checkPlace(checker, needed);
        try checkLentOnce(checker, checker.changes.items[0..i], needed);
    };
    for (checker.contents.items) |contents| try checkContents(checker, contents);
    try waits.checkAll(checker);
    for (checker.program.interfaces.items) |interface| {
        for (interface.answers.items) |answer| for (answer.parts) |part| {
            if (part == .function) try checkAnswer(checker, interface.name, part.function);
        };
    }
    for (checker.program.things.items) |thing| for (thing.answers) |answer| {
        if (answer) |function| try checkAnswer(checker, thing.kind.name, function);
    };
}

/// Goes on until nobody new is found, because functions call each other.
fn findWhatFunctionsDo(checker: *Checker) void {
    var found_more = true;
    while (found_more) {
        found_more = false;
        for (checker.changes.items) |needed| if (needed.by) |by| {
            if (needed.happens() and learn(by, needed)) found_more = true;
            if (needed.isUnsure() and !by.is_unsure) {
                by.is_unsure = true;
                found_more = true;
            }
        };
    }
}

/// `user?.rename()` changes the user itself, if that is what it does.
fn lendUnnamed(checker: *Checker) void {
    for (checker.changes.items) |needed| {
        const place = needed.place orelse continue;
        const root = rootOf(place) orelse continue;
        const is_changed = needed.happens() and root.isUnnamed() and !root.type.isThing();
        if (is_changed) root.lent = true;
    }
}

/// Whether something new is known about the function that does this.
fn learn(by: *Function, needed: Needed) bool {
    const place = needed.place orelse {
        const is_new = (needed.mayWait() and !by.waits) or (needed.maySend() and !by.sends);
        by.waits = by.waits or needed.mayWait();
        by.sends = by.sends or needed.maySend();
        return is_new;
    };
    if (needed.outside or by.self == null or rootOf(place) != by.self) return false;
    const changes_state = if (needed.called) |function| function.changes_state else isState(place);
    const is_new = !by.changes_self or (changes_state and !by.changes_state);
    by.changes_self = true;
    by.changes_state = by.changes_state or changes_state;
    return is_new;
}

/// The field in which a thing keeps its state.
pub fn isState(place: *const Expr) bool {
    if (place.is != .field or place.is.field.of.is != .held) return false;
    return place.is.field.of.is.held.type.is.thing.state_field == place.is.field.index;
}

fn checkWatched(checker: *Checker, watched: Watched) error{OutOfMemory}!void {
    for (checker.changes.items[watched.from..watched.to]) |needed| {
        if (!needed.happens() or needed.isLater() or !mayMeet(needed.place, watched.place)) continue;
        if (needed.part != null and needed.part == watched.locals[0]) continue;
        for (watched.locals) |local| {
            local.disturbed = true;
            if (!local.lent) continue;
            const name = if (local.isUnnamed()) "what stands before ?." else local.name;
            try checker.mistakes.add(watched.scope.file.source, needed.span, "{s} is a part of this, so it cannot change now", .{name});
        }
        return;
    }
}

/// Whether changing the one may change what the other shows.
pub fn mayMeet(changed: ?*const Expr, looked_at: *const Expr) bool {
    const is_same = changed != null and overlap(changed.?, looked_at);
    return is_same or mayMeetOnTheWay(changed, looked_at);
}

/// Whether it may change what leads there.
fn mayMeetOnTheWay(changed: ?*const Expr, looked_at: *const Expr) bool {
    if (outer(looked_at)) |around| {
        const default = if (looked_at.is == .entry) looked_at.is.entry.default else null;
        const is_held = looked_at.is == .held and mayBeHeldBy(changed, around);
        return is_held or mayMeetOnTheWay(changed, around) or (default != null and mayMeet(changed, default.?));
    }
    return switch (looked_at.is) {
        .as, .convert => |of| mayMeet(changed, of),
        .choice => |choice| mayMeet(changed, choice.yes) or mayMeet(changed, choice.no),
        .missing => |missing| mayMeet(changed, missing.of) or mayMeetWorth(changed, missing.then),
        .there => |there| mayMeet(changed, there.of) or mayMeet(changed, there.then),
        .match => |match| mayMeet(changed, match.of) or for (match.arms) |arm| {
            if (mayMeetWorth(changed, arm.body)) break true;
        } else false,
        .questions => |questions| for (questions) |question| {
            if (mayMeetWorth(changed, question.body)) break true;
        } else false,
        else => false,
    };
}

fn mayMeetWorth(changed: ?*const Expr, block: Block) bool {
    return block.value != null and mayMeet(changed, block.value.?);
}

/// Two names can stand for the same thing.
fn mayBeHeldBy(changed: ?*const Expr, thing: *const Expr) bool {
    const place = changed orelse return true;
    const other = if (place.type.is == .thing) place else thingOf(place) orelse return false;
    return other.type == thing.type;
}

/// The thing that holds this.
pub fn thingOf(place: *const Expr) ?*const Expr {
    if (place.is == .held) return place.is.held;
    return thingOf(outer(place) orelse return null);
}

/// The variable that a place is in.
pub fn rootOf(place: *const Expr) ?*Local {
    if (place.is == .local) return place.is.local;
    return rootOf(outer(place) orelse return null);
}

fn checkPlace(checker: *Checker, needed: Needed) error{OutOfMemory}!void {
    const mistakes = checker.mistakes;
    const source = needed.scope.file.source;
    const place = needed.place.?;
    const thing = if (needed.called != null and place.type.is == .thing) place else thingOf(place);
    if (thing) |holder| {
        const self = if (needed.by) |function| function.self else null;
        const is_self = self != null and holder.is == .local and holder.is.local == self;
        if (!is_self) return mistakes.add(source, needed.span, "only a {f} itself changes what it holds. Send it something instead", .{holder.type});
    }
    if (closedField(needed.scope, place)) |name| {
        return mistakes.add(source, needed.span, "{s} can only be changed by its own module", .{name});
    }
    const local = rootOf(place) orelse return mistakes.add(source, needed.span, "this has no place where a change would stay", .{});
    if (needed.outside) return mistakes.add(source, needed.span, "{s} belongs to the outside, and in here is only a copy of it", .{local.name});
    if (local.can_change or local.lent) return;
    try mistakes.add(source, needed.span, "{s} cannot change. Make it with var, or receive it as &", .{local.name});
}

/// Two that change the same place at once would not see what the other does.
fn checkLentOnce(checker: *Checker, earlier: []const Needed, needed: Needed) error{OutOfMemory}!void {
    var i = earlier.len;
    while (i > 0) : (i -= 1) {
        const other = earlier[i - 1];
        // What stands inside of a call is found after the call has begun.
        if (other.call < needed.call) return;
        const is_twice = other.place != null and other.call == needed.call and other.happens() and overlap(other.place.?, needed.place.?);
        if (!is_twice) continue;
        const name = rootOf(needed.place.?).?.name;
        return checker.mistakes.add(needed.scope.file.source, needed.span, "this call changes {s} already, and nothing is lent twice at once", .{name});
    }
}

/// What is lent to a call belongs to it alone, until it ends.
fn checkContents(checker: *Checker, contents: Contents) error{OutOfMemory}!void {
    const inside = contents.written_here orelse return;
    for (contents.in_call.of(checker)) |lent| {
        // A thing is not lent. It only changes itself, also from here.
        const is_lent = lent.call == contents.call and lent.place != null and !lent.place.?.type.isThing();
        if (!is_lent or !lent.happens()) continue;
        for (inside.changes.of(checker)) |needed| {
            const is_both = needed.place != null and needed.happens() and overlap(lent.place.?, needed.place.?);
            if (!is_both) continue;
            const name = rootOf(needed.place.?).?.name;
            return checker.mistakes.add(needed.scope.file.source, needed.span, "{s} is lent to this call, so its contents cannot change it", .{name});
        }
    }
}

/// `pair.a` and `pair.b` are apart. `list[i]` and `list[j]` may be the same.
pub fn overlap(one: *const Expr, other: *const Expr) bool {
    if (rootOf(one) == null or rootOf(one) != rootOf(other)) return false;
    var deeper = one;
    var flatter = other;
    if (depth(deeper) < depth(flatter)) std.mem.swap(*const Expr, &deeper, &flatter);
    while (depth(deeper) > depth(flatter)) deeper = outer(deeper).?;

    while (outer(deeper)) |around| {
        const is_apart = deeper.is == .field and flatter.is == .field and deeper.is.field.index != flatter.is.field.index;
        if (is_apart) return false;
        deeper = around;
        flatter = outer(flatter).?;
    }
    return true;
}

fn depth(place: *const Expr) usize {
    return if (outer(place)) |around| depth(around) + 1 else 0;
}

/// What a part of something is in.
pub fn outer(place: *const Expr) ?*const Expr {
    return switch (place.is) {
        .field => |field| field.of,
        .item => |item| item.of,
        .entry => |entry| entry.of,
        .some => |some| some.of,
        .held => |thing| thing,
        .inside_state => |state| state.of,
        .in_state => |state| state.of,
        else => null,
    };
}

fn closedField(scope: Scope, place: *const Expr) ?[]const u8 {
    if (place.is == .field and place.is.field.of.type.is == .structure) {
        const structure = place.is.field.of.type.is.structure;
        const field = structure.fields[place.is.field.index];
        if (structure.scope.module != scope.module and !field.open) return field.name;
    }
    return closedField(scope, outer(place) orelse return null);
}

fn checkAnswer(checker: *Checker, promised_by: []const u8, function: *const Function) error{OutOfMemory}!void {
    if (!function.changes_self) return;
    const span = switch (function.declared) {
        inline else => |declared| declared.name.span,
    };
    try checker.mistakes.add(function.scope.file.source, span, "{s} promises {s}, and no promise may change its value", .{ promised_by, function.name });
}
