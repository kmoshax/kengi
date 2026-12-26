//! Who has to give the memory of a value back, and whether somebody changes a value while others look at it.
const std = @import("std");
const changes = @import("../check/changes.zig");
const code = @import("../check/code.zig");
const inside = @import("../check/inside.zig");
const program = @import("../check/program.zig");
const Expr = code.Expr;
const Local = program.Local;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub const Owner = enum {
    /// It has no memory, or only what is written in the program.
    nobody,
    /// It is looked at where it is, and stays there.
    other,
    /// Whoever asked for it.
    receiver,

    fn with(self: Owner, also: Owner) Owner {
        return if (@backingInt(self) > @backingInt(also)) self else also;
    }
};

pub fn ownerOf(w: *const Writer, value: *const Expr) Owner {
    if (!value.type.holdsMemory()) return .nobody;
    if (w.named.contains(value)) return .other;
    return switch (value.is) {
        .local, .before, .constant, .held, .inside_state, .in_state => .other,

        .field => |field| ownerOf(w, field.of),
        .as => |of| ownerOf(w, of),
        .item => |item| ownerOfPart(w, item.of, value),
        .some => |some| if (isPlace(some.of)) ownerOfPart(w, some.of, value) else .receiver,
        .entry => |entry| {
            const usual: Owner = if (entry.default) |default| ownerOf(w, default) else .nobody;
            return ownerOfPart(w, entry.of, value).with(usual);
        },

        .make => |parts| if (goesDeep(value)) .receiver else ownerOfAll(w, parts),
        .case => |case| if (goesDeep(value)) .receiver else ownerOfAll(w, case.carries),
        .fill => |item| ownerOfAll(w, &.{item}),
        .list => |items| if (value.type.is == .array or items.len == 0) ownerOfAll(w, items) else .receiver,
        .map => |pairs| if (pairs.len == 0) .nobody else .receiver,
        .repeated => .receiver,
        .function => |function| if (function.is_lent or function.uses.len == 0) .nobody else .receiver,
        .convert => |of| if (value.type.is == .maybe) ownerOf(w, of) else .receiver,

        .choice => |choice| ownerOf(w, choice.yes).with(ownerOf(w, choice.no)),
        .missing => |missing| ownerOf(w, missing.of).with(ownerOfBlock(w, missing.then)),
        .there => |there| if (ownerOf(w, there.of) == .receiver or there.local.disturbed) .receiver else ownerOf(w, there.then),
        .match => |match| if (ownerOf(w, match.of) == .receiver or copiesParts(match)) .receiver else ownerOfAnswers(w, match.arms),
        .questions => |questions| ownerOfAnswers(w, questions),

        .join, .case_field, .call, .call_value, .ask, .wait, .together, .everyone, .failed, .attempt => .receiver,
        else => .nobody,
    };
}

/// Whether one of the parts of this new value needs a place elsewhere. What is missing needs none.
pub fn goesDeep(made: *const Expr) bool {
    const fields, const parts = switch (made.is) {
        .make => |parts| .{ if (made.type.is == .structure) made.type.is.structure.fields else return false, parts },
        .case => |case| .{ made.type.is.enumeration.cases[case.index].carries, case.carries },
        else => return false,
    };
    for (fields, parts) |field, part| if (field.deep and part.is != .null) return true;
    return false;
}

/// Of something that is changed at the same time, there has to be a copy.
fn ownerOfPart(w: *const Writer, of: *const Expr, part: *const Expr) Owner {
    return if (isDisturbedBy(w, of, part)) .receiver else ownerOf(w, of);
}

/// Whoever puts parts together owns the whole, unless there is nothing to own.
fn ownerOfAll(w: *const Writer, parts: []const *const Expr) Owner {
    for (parts) |part| if (ownerOf(w, part) != .nobody) return .receiver;
    return .nobody;
}

/// What it takes out of a case is changed meanwhile, so it looks at copies that go with it.
fn copiesParts(match: code.Match) bool {
    for (match.arms) |arm| for (arm.patterns) |pattern| {
        if (pattern != .case) continue;
        for (pattern.case.carries) |local| if (local != null and local.?.disturbed) return true;
    };
    return false;
}

fn ownerOfAnswers(w: *const Writer, answers: anytype) Owner {
    var found: Owner = .nobody;
    for (answers) |answer| found = found.with(ownerOfBlock(w, answer.body));
    return found;
}

fn ownerOfBlock(w: *const Writer, block: code.Block) Owner {
    return if (block.value) |value| ownerOf(w, value) else .nobody;
}

/// It has a place of its own, or may show a part of one.
pub fn isPlace(value: *const Expr) bool {
    return switch (value.is) {
        .local, .before, .constant, .case_field, .held, .inside_state, .in_state => true,
        .field => |field| isPlace(field.of),
        .item => |item| isPlace(item.of),
        .some => |some| isPlace(some.of),
        .as => |of| isPlace(of),
        .entry => |entry| isPlace(entry.of) or (entry.default != null and isPlace(entry.default.?)),
        .convert => |of| value.type.is == .maybe and isPlace(of),
        .choice => |choice| isPlace(choice.yes) or isPlace(choice.no),
        .missing => |missing| isPlace(missing.of) or givesPlace(missing.then),
        .failed => |failed| givesPlace(failed.then),
        .there => |there| isPlace(there.then),
        // What is written in Zig may give a part of what it was given.
        .call => |call| call.function.native,
        .match => |match| for (match.arms) |arm| {
            if (givesPlace(arm.body)) break true;
        } else false,
        .questions => |questions| for (questions) |question| {
            if (givesPlace(question.body)) break true;
        } else false,
        else => false,
    };
}

fn givesPlace(block: code.Block) bool {
    return block.value != null and isPlace(block.value.?);
}

/// `value` is only looked at while `whole` is worked out, which it is a part of, and which changes it.
pub fn isDisturbedBy(w: *const Writer, value: *const Expr, whole: *const Expr) bool {
    return !isSmall(value.type) and isPlace(value) and isChangedBy(w, value, whole);
}

pub fn isChangedBy(w: *const Writer, value: *const Expr, other: *const Expr) bool {
    var changing: Changing = .of(w, value);
    try changing.value(other);
    return changing.found;
}

pub fn isChangedIn(w: *const Writer, value: *const Expr, block: code.Block) bool {
    var changing: Changing = .of(w, value);
    try changing.block(block);
    return changing.found;
}

/// Whether somebody in there may have what `value` looks at, because nobody needs it afterwards.
pub fn isTakenBy(w: *const Writer, value: *const Expr, other: *const Expr) bool {
    var taking: Taking = .{ .w = w, .looked_at = value };
    try taking.value(other);
    return taking.found;
}

const Taking = struct {
    w: *const Writer,
    looked_at: *const Expr,
    found: bool = false,

    pub fn value(self: *Taking, other: *const Expr) error{}!void {
        if (self.w.last_uses.contains(other) and looksAt(self.looked_at, other)) self.found = true;
        if (!self.found) try inside.ofValue(other, self);
    }

    pub fn block(self: *Taking, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }
};

/// Looks for whatever changes the place of `looked_at`.
const Changing = struct {
    looked_at: *const Expr,
    /// What is sent here arrives at once.
    sends_now: bool,
    found: bool = false,

    fn of(w: *const Writer, looked_at: *const Expr) Changing {
        return .{ .looked_at = looked_at, .sends_now = !changes.isAtWork(w.place.function) };
    }

    pub fn value(self: *Changing, other: *const Expr) error{}!void {
        switch (other.is) {
            .lend => |place| self.changed(place),
            .call => |call| {
                if (call.function.changes_self) self.changed(call.self.?);
                if (self.letsOthersWork(call.function)) self.othersWork();
                for (call.values) |given| if (isUnknownFunction(given)) self.othersWork();
            },
            .call_value => self.othersWork(),
            .ask => |ask| {
                const asked: changes.Asked = .{ .of = ask.of.type, .promise = ask.promise };
                if (asked.does(.waits) or (self.sends_now and asked.does(.sends))) self.othersWork();
            },
            .wait, .together => self.othersWork(),
            .remove => if (self.sends_now) self.othersWork(),
            .named => |function| if (self.letsOthersWork(function)) self.othersWork(),
            .there => |there| if (there.local.lent) self.changed(there.of),
            else => {},
        }
        if (!self.found) try inside.ofValue(other, self);
    }

    pub fn statement(self: *Changing, other: code.Statement) error{}!void {
        switch (other) {
            .change => |change| for (change.to) |to| if (to) |place| self.changed(place),
            .each => |each| if (each.lent) self.changed(each.of),
            .choice => |choice| if (choice.condition.local) |local| if (local.lent) self.changed(choice.condition.value),
            .send => if (self.sends_now) self.othersWork(),
            else => {},
        }
        if (!self.found) try inside.ofStatement(other, self);
    }

    pub fn block(self: *Changing, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }

    fn changed(self: *Changing, place: *const Expr) void {
        if (looksAt(self.looked_at, place) or changes.mayMeet(place, self.looked_at)) self.found = true;
    }

    fn letsOthersWork(self: *const Changing, function: *const program.Function) bool {
        return function.waits or (function.sends and self.sends_now);
    }

    /// They may change whatever things hold.
    fn othersWork(self: *Changing) void {
        if (looksAtThing(self.looked_at)) self.found = true;
    }
};

/// Nobody knows here what it does.
fn isUnknownFunction(value: *const Expr) bool {
    return value.type.present().is == .function and value.is != .function and value.is != .named;
}

/// Whether working out `value` needs something in `place`.
pub fn looksAt(value: *const Expr, place: *const Expr) bool {
    var looking: Looking = .{ .place = place };
    try looking.value(value);
    return looking.found;
}

fn looksAtThing(value: *const Expr) bool {
    var looking: Looking = .{ .place = null };
    try looking.value(value);
    return looking.found;
}

const Looking = struct {
    /// Missing when any thing is looked for.
    place: ?*const Expr,
    found: bool = false,

    pub fn value(self: *Looking, other: *const Expr) error{}!void {
        if (changes.rootOf(other)) |local| return self.placeIn(local, other);
        // It may be the same place, and is seldom changed while it is used.
        if (other.is == .before) self.found = true;
        if (other.is == .held and self.place == null) self.found = true;
        try inside.ofValue(other, self);
    }

    /// `level.rooms[i]` looks at `i`, but not at the other fields of `level`.
    fn placeIn(self: *Looking, local: *const Local, other: *const Expr) error{}!void {
        if (self.place) |place| if (changes.overlap(place, other)) {
            self.found = true;
        };
        if (local.part_of) |whole| try self.value(whole);

        var part = other;
        while (changes.outer(part)) |around| : (part = around) switch (part.is) {
            .held => if (self.place == null) {
                self.found = true;
            },
            .item => |item| try self.value(item.at),
            .some => |some| {
                try self.value(some.range.from);
                try self.value(some.range.to);
            },
            .entry => |entry| {
                try self.value(entry.key);
                if (entry.default) |default| try self.value(default);
            },
            else => {},
        };
    }

    pub fn block(self: *Looking, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }
};

/// Working it out changes nothing.
pub fn isStill(value: *const Expr) bool {
    return switch (value.is) {
        .whole, .decimal, .text, .letter, .boolean, .null, .local, .constant => true,
        .field => |field| isStill(field.of),
        .convert, .minus, .not => |of| isStill(of),
        .two => |two| isStill(two.left) and isStill(two.right),
        else => false,
    };
}

/// It may end the function, or this round of a loop.
pub fn mayLeave(value: *const Expr) bool {
    var leaving: Leaving = .{};
    try leaving.value(value);
    return leaving.found;
}

const Leaving = struct {
    found: bool = false,

    pub fn value(self: *Leaving, other: *const Expr) error{}!void {
        switch (other.is) {
            .attempt, .leave => self.found = true,
            // It only leaves itself.
            .function => {},
            else => try inside.ofValue(other, self),
        }
    }

    pub fn statement(self: *Leaving, other: code.Statement) error{}!void {
        if (other == .leave) self.found = true else try inside.ofStatement(other, self);
    }

    pub fn block(self: *Leaving, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }
};

/// Zig has worked it out before it goes on.
pub fn isSmall(type_: *const Type) bool {
    return switch (type_.is) {
        .number, .letter, .boolean, .range => true,
        else => false,
    };
}
