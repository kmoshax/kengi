//! Where something is needed for the last time. Whoever keeps it there may have it, and nobody has to copy it.
//! A function is gone through from its end to its beginning, with everything that is still needed after that.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const calls_ = @import("calls.zig");
const code = @import("../check/code.zig");
const inside = @import("../check/inside.zig");
const program = @import("../check/program.zig");
const statements = @import("statements.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Local = program.Local;
const Receivers = @import("receivers.zig").Receivers;
const Writer = @import("writer.zig").Writer;

/// Fills `w.last_uses` and `w.kept`.
pub fn findAll(w: *Writer) Error!void {
    var receivers: Receivers = .{ .w = w };
    for (w.program.functions.items) |function| {
        const block = function.body orelse continue;
        w.place = .{ .function = function };
        var going: Going = .{ .w = w, .receivers = &receivers };
        try going.showsAfterwards(function);
        try going.wholeFunction(block);
    }
    w.place = .{};

    for (w.program.things.items) |thing| for (thing.handlers) |handler| {
        for (handler.answers.items) |answer| try giveAll(&receivers, answer.function);
    };
    if (w.program.main) |main| try giveAll(&receivers, main);
    try receivers.decide();
}

fn giveAll(receivers: *Receivers, function: *const program.Function) Error!void {
    for (function.receives) |each| try receivers.give(each.local);
}

const Want = union(enum) {
    seen,
    /// Stored somewhere.
    kept,
    /// Given to this one, which may keep it. Of a function that is a value, nobody knows what it receives it as.
    passed: ?*const Local,
};

/// A variable, or something in one of its fields.
const Part = struct {
    local: *const Local,
    field: ?usize = null,

    fn meets(self: Part, other: Part) bool {
        if (self.local != other.local) return false;
        return self.field == null or other.field == null or self.field == other.field;
    }

    fn meetsAny(self: Part, parts: Parts) bool {
        for (parts.items) |part| if (self.meets(part)) return true;
        return false;
    }

    /// Adding it would say nothing new.
    fn isIn(self: Part, parts: Parts) bool {
        for (parts.items) |part| {
            const is_covered = self.local == part.local and (part.field == null or part.field == self.field);
            if (is_covered) return true;
        }
        return false;
    }
};

const Parts = std.ArrayList(Part);

const Going = struct {
    w: *Writer,
    receivers: *Receivers,
    /// What is needed after this.
    needed: Parts = .empty,
    /// What others beside this look at until all of it is done.
    seen: Parts = .empty,
    /// What is done when the block ends needs these, whatever happens until then.
    later: Parts = .empty,
    /// It belongs to the function around this one, which may be called again.
    outside: []const *Local = &.{},
    /// What this function changes for somebody else, who looks at it afterwards. Meanwhile nobody does, unless others work.
    shown_afterwards: std.ArrayList(*const Local) = .empty,
    /// Items of loops. What they are in is seen until the loop is done, so using them says nothing new.
    items: std.ArrayList(*const Local) = .empty,
    loop: Loop = .{},
    /// What `code.Expr.before` stands for.
    changed: ?*const Expr = null,
    /// What the next round of a loop needs is found by going through it once before.
    is_certain: bool = true,

    const Loop = struct { after: Parts = .empty, again: Parts = .empty };

    fn showsAfterwards(self: *Going, function: *const program.Function) Error!void {
        for (function.receives) |each| if (each.local.lent and !each.local.type.isThing()) try self.showAfterwards(each.local);
        const of = function.self orelse return;
        if (function.changes_self) try self.showAfterwards(of);
    }

    fn showAfterwards(self: *Going, local: *const Local) Error!void {
        try self.shown_afterwards.append(self.w.arena, local);
        try self.w.owned.put(self.w.arena, local, .surely);
        try self.addUse(.{ .local = local }, &self.needed);
    }

    fn isShownAfterwards(self: *const Going, local: *const Local) bool {
        return std.mem.indexOfScalar(*const Local, self.shown_afterwards.items, local) != null;
    }

    /// Whoever works here may look at everything that belongs to somebody else.
    fn addWhatOthersSee(self: *Going, to: *Parts) Error!void {
        for (self.shown_afterwards.items) |local| try self.addUse(.{ .local = local }, to);
    }

    fn partOf(self: *const Going, place_: *const Expr) ?Part {
        return switch (place_.is) {
            .local => |local| .{ .local = local },
            .field => |field| if (self.ownerOfField(field.of)) |local| .{ .local = local, .field = field.index } else self.partOf(field.of),
            .item => |item| self.partOf(item.of),
            else => null,
        };
    }

    /// The part that this place is, with nothing beside it.
    fn wholePart(self: *const Going, place_: *const Expr) ?Part {
        return switch (place_.is) {
            .local => self.partOf(place_),
            .field => |field| if (field.of.type.is == .structure and self.ownerOfField(field.of) != null) self.partOf(place_) else null,
            else => null,
        };
    }

    /// The variable that has this field, or the thing that is at work.
    fn ownerOfField(self: *const Going, of: *const Expr) ?*const Local {
        return switch (of.is) {
            .local => |local| local,
            .held => |thing| if (thing.is == .local and self.isShownAfterwards(thing.is.local)) thing.is.local else null,
            else => null,
        };
    }

    fn wholeFunction(self: *Going, block: code.Block) Error!void {
        const gives_something = block.value != null and block.value.?.type.is != .nothing;
        try self.goThrough(block, if (gives_something) .kept else .seen);
    }

    fn goThrough(self: *Going, block: code.Block, want: Want) Error!void {
        const outer_later = self.later.items.len;
        const before = try self.w.arena.alloc(usize, block.statements.len);
        for (block.statements, before) |each, *count| {
            count.* = self.later.items.len;
            if (each == .later) try self.addUses(each.later, &self.later);
        }

        if (block.value) |given| try self.value(given, want);
        var i = block.statements.len;
        while (i > 0) {
            i -= 1;
            self.later.shrinkRetainingCapacity(before[i]);
            try self.statement(block.statements[i]);
        }
        self.later.shrinkRetainingCapacity(outer_later);
    }

    fn statement(self: *Going, is: code.Statement) Error!void {
        switch (is) {
            .local => |local| {
                for (local.locals) |each| {
                    self.forget(each);
                    try self.receivers.give(each);
                }
                try self.value(local.value, .kept);
            },
            .change => |change| try self.changes(change.to, change.value),
            .do => |done| try self.value(done, .seen),
            .later => |done| {
                const was_certain = self.is_certain;
                self.is_certain = false;
                try self.value(done, .seen);
                self.is_certain = was_certain;
            },
            .choice => |choice| {
                const after = try self.copyOf(self.needed);
                try self.goThrough(choice.otherwise, .seen);
                const otherwise = self.needed;
                self.needed = after;
                try self.goThrough(choice.then, .seen);
                try self.addAll(otherwise);
                try self.condition(choice.condition);
            },
            .repeat => |repeat| try self.rounds(.{ .condition = repeat.condition, .body = repeat.body }),
            .count => |count| {
                try self.rounds(.{ .body = count.body, .locals = &.{count.local} });
                try self.all(&.{ .{ .value = count.range.from }, .{ .value = count.range.to } });
            },
            .each => |each| {
                const already_seen = self.seen.items.len;
                try self.addUses(each.of, &self.seen);
                for (each.locals) |local| try self.items.append(self.w.arena, local);
                try self.rounds(.{ .body = each.body, .locals = each.locals });
                self.seen.shrinkRetainingCapacity(already_seen);
                try self.value(each.of, if (givesItems(each)) .{ .passed = each.locals[0] } else .seen);
            },
            .leave => |leave| try self.leaves(leave),
            .send => |message| try self.sends(message),
        }
    }

    const Rounds = struct { condition: ?code.Condition = null, body: code.Block, locals: []const *Local = &.{} };

    fn rounds(self: *Going, each: Rounds) Error!void {
        const outer = self.loop;
        const was_certain = self.is_certain;
        const after = try self.copyOf(self.needed);

        self.is_certain = false;
        self.loop = .{ .after = after, .again = after };
        try self.round(each);
        if (was_certain) {
            self.is_certain = true;
            self.loop.again = try self.copyOf(self.needed);
            try self.round(each);
        }
        self.loop = outer;
    }

    fn round(self: *Going, each: Rounds) Error!void {
        try self.goThrough(each.body, .seen);
        for (each.locals) |local| self.forget(local);
        try self.addAll(self.loop.after);
        if (each.condition) |condition_| try self.condition(condition_);
    }

    fn condition(self: *Going, asked: code.Condition) Error!void {
        const local = asked.local orelse return self.value(asked.value, .seen);
        if (statements.howToShow(local) == .shown) return self.shown(asked.value, local);

        try self.receivers.give(local);
        self.forget(local);
        try self.value(asked.value, .kept);
    }

    /// `local` is only a name for it, unless it belongs to nobody else.
    fn shown(self: *Going, of: *const Expr, local: *const Local) Error!void {
        const want = self.wantOfShown(of);
        if (want == .kept) try self.receivers.give(local);
        self.forget(local);
        try self.value(of, want);
    }

    /// What nobody owns yet belongs to whoever gives it a name.
    fn wantOfShown(self: *Going, of: *const Expr) Want {
        return if (borrowing.ownerOf(self.w, of) == .receiver) .kept else .seen;
    }

    /// Places come first, then the value, and then the places change.
    fn changes(self: *Going, places: []const code.Place, new: *const Expr) Error!void {
        var some: std.ArrayList(*const Expr) = .empty;
        for (places) |each| if (each) |place_| try some.append(self.w.arena, place_);
        const to = some.items;

        if (new.addition()) |added| {
            try self.addUses(to[0], &self.needed);
            try self.value(added, .{ .passed = null });
            return self.within(to[0]);
        }
        for (to) |place_| if (self.wholePart(place_)) |part| try self.forgetPart(place_, part);
        for (to) |place_| if (self.wholePart(place_) == null) try self.addUses(place_, &self.needed);

        const before = self.changed;
        self.changed = if (to.len > 0) to[0] else null;
        try self.value(new, .kept);
        self.changed = before;

        var i = to.len;
        while (i > 0) {
            i -= 1;
            try self.within(to[i]);
        }
    }

    /// Everything that has to be worked out to find a place.
    fn within(self: *Going, place_: *const Expr) Error!void {
        switch (place_.is) {
            .local => {},
            .field => |field| try self.within(field.of),
            .item => |item| {
                try self.value(item.at, .seen);
                try self.within(item.of);
            },
            .entry => |entry| {
                if (entry.default) |default| try self.value(default, .kept);
                try self.value(entry.key, .seen);
                try self.within(entry.of);
            },
            else => try self.value(place_, .seen),
        }
    }

    fn leaves(self: *Going, leave: code.Leave) Error!void {
        const next: Parts = switch (leave) {
            .@"break" => self.loop.after,
            .@"continue" => self.loop.again,
            .@"return", .fail => .empty,
        };
        self.needed = try self.copyOf(next);
        switch (leave) {
            .@"break", .@"continue" => {},
            .@"return", .fail => try self.addWhatOthersSee(&self.needed),
        }
        switch (leave) {
            .@"break", .@"continue" => {},
            .@"return" => |given| if (given) |present| try self.value(present, .kept),
            .fail => |mistake| try self.value(mistake, .kept),
        }
    }

    fn sends(self: *Going, message: code.Message) Error!void {
        try self.addWhatOthersSee(&self.needed);
        try self.allBehind(.{ .value = message.to }, message.values, .kept);
    }

    fn value(self: *Going, of: *const Expr, want: Want) Error!void {
        if (self.partOf(of)) |part| return self.place(of, part, want);
        if (!isQuiet(of)) try self.addWhatOthersSee(&self.needed);
        try self.hand(of, want);
        switch (of.is) {
            .before => try self.addUses(of, &self.needed),

            .make, .list => |parts| try self.several(parts, .kept),
            .join => |parts| try self.several(parts, if (of.type.is == .list) .{ .passed = null } else .seen),
            .case => |case| try self.several(case.carries, .kept),
            .fill, .attempt => |given| try self.value(given, .kept),
            .repeated => |repeated| {
                try self.value(repeated.count, .seen);
                try self.value(repeated.value, .kept);
            },
            .map => |pairs| {
                var i = pairs.len;
                while (i > 0) {
                    i -= 1;
                    try self.several(&pairs[i], .kept);
                }
            },
            .convert => |given| try self.value(given, switch (of.type.is) {
                .maybe => want,
                .interface => .kept,
                else => .seen,
            }),

            .call => |call| try self.calls(call),
            .call_value => |call| try self.allBehind(.{ .value = call.of }, call.values, .{ .passed = null }),
            .wait => |message| try self.sends(message),
            .together => |functions| try self.several(functions, .seen),
            .function => |function| {
                if (self.is_certain) {
                    for (function.receives) |local| try self.receivers.giveOrLend(local);
                    var inner: Going = .{ .w = self.w, .receivers = self.receivers, .outside = function.uses };
                    try inner.wholeFunction(function.body);
                }
                try self.addUses(of, &self.needed);
            },

            .named => |function| for (function.receives) |each| try self.receivers.giveOrLend(each.local),

            .entry => |entry| {
                const after = try self.copyOf(self.needed);
                if (entry.default) |default| try self.value(default, want);
                try self.addAll(after);
                try self.all(&.{ .{ .value = entry.of }, .{ .value = entry.key } });
            },
            .choice => |choice| {
                const after = try self.copyOf(self.needed);
                try self.value(choice.no, want);
                const no = self.needed;
                self.needed = after;
                try self.value(choice.yes, want);
                try self.addAll(no);
                try self.value(choice.condition, .seen);
            },
            .missing => |missing| {
                const after = try self.copyOf(self.needed);
                try self.goThrough(missing.then, want);
                // It is missing there, so there is nothing that anybody could take.
                if (self.wholePart(missing.of)) |part| try self.forgetPart(missing.of, part);
                try self.addAll(after);
                try self.value(missing.of, want);
            },
            .there => |there| {
                const after = try self.copyOf(self.needed);
                try self.value(there.then, want);
                try self.addAll(after);
                try self.shown(there.of, there.local);
            },
            .failed => |failed| {
                const after = try self.copyOf(self.needed);
                try self.goThrough(failed.then, .kept);
                try self.addAll(after);
                if (failed.mistake) |mistake| {
                    self.forget(mistake);
                    try self.receivers.give(mistake);
                }
                try self.value(failed.of, .kept);
            },
            .match => |match| try self.matches(match, want),
            .questions => |questions| {
                const after = self.needed;
                var others: Parts = .empty;
                var i = questions.len;
                while (i > 0) {
                    i -= 1;
                    self.needed = try self.copyOf(after);
                    try self.goThrough(questions[i].body, want);
                    try self.addAll(others);
                    if (questions[i].asked) |asked| try self.value(asked, .seen);
                    others = self.needed;
                }
            },
            .leave => |leave| try self.leaves(leave),

            else => {
                var parts: Collected = .{ .arena = self.w.arena };
                try inside.ofValue(of, &parts);
                try self.several(parts.found.items, .seen);
            },
        }
    }

    fn matches(self: *Going, match: code.Match, want: Want) Error!void {
        const after = self.needed;
        var others: Parts = .empty;
        for (match.arms) |arm| {
            self.needed = try self.copyOf(after);
            try self.goThrough(arm.body, want);
            const already_seen = self.seen.items.len;
            try self.addUses(match.of, &self.seen);
            for (arm.patterns) |pattern| switch (pattern) {
                .case => |case| for (case.carries) |carried| if (carried) |local| self.forget(local),
                .missing => {},
                .value => |same| try self.value(same, .seen),
                .range => |range| try self.several(&.{ range.from, range.to }, .seen),
            };
            self.seen.shrinkRetainingCapacity(already_seen);
            try self.addAll(others);
            others = self.needed;
        }
        try self.value(match.of, self.wantOfShown(match.of));
    }

    fn calls(self: *Going, call: @FieldType(Expr.Is, "call")) Error!void {
        const function = call.function;
        const operands = try self.w.arena.alloc(Operand, call.values.len + 1);
        for (call.values, 0..) |given, i| {
            const keeps = function.native and function.changes_self;
            const want: Want = if (keeps) .kept else if (function.native) .seen else .{ .passed = function.receives[i].local };
            operands[i + 1] = .{ .value = given, .want = want };
        }
        const self_ = call.self orelse return self.all(operands[1..]);
        operands[0] = .{ .value = self_, .want = if (function.native) .seen else .{ .passed = function.self.? } };
        try self.all(operands);
    }

    fn place(self: *Going, of: *const Expr, part: Part, want: Want) Error!void {
        const is_last = !part.meetsAny(self.needed) and !part.meetsAny(self.seen) and !part.meetsAny(self.later);
        const is_mine = std.mem.indexOfScalar(*const Local, self.outside, part.local) == null;
        if (self.is_certain) {
            const is_free = is_last and is_mine and (self.isShownAfterwards(part.local) or !values.isPointer(self.w, part.local));
            if (is_free) try self.w.last_uses.put(self.w.arena, of, {});
            try self.goesTo(of, part.local, want, is_free);
        }
        try self.addUse(part, &self.needed);
        try self.within(of);
    }

    fn goesTo(self: *Going, of: *const Expr, local: *const Local, want: Want, is_free: bool) Error!void {
        const to = switch (want) {
            .seen => return,
            .kept => null,
            .passed => |to| to,
        };
        if (is_free and self.isShownAfterwards(local)) return if (to) |receiver| self.receivers.give(receiver);

        // What only shows a list cannot give its items away.
        const may_pass = is_free and (local.owned or !isInList(of));
        if (!may_pass) return if (to) |receiver| self.receivers.lend(receiver);
        if (to) |receiver| try self.receivers.pass(local, receiver) else try self.receivers.store(local);
    }

    /// The same for what has no name yet.
    fn hand(self: *Going, of: *const Expr, want: Want) Error!void {
        const to = if (want == .passed) want.passed orelse return else return;
        if (!self.is_certain or values.hasAnswers(of)) return;

        const owner = borrowing.ownerOf(self.w, of);
        const may_be_part = of.is == .call and calls_.mayGivePart(of.is.call.function);
        if (owner == .receiver) try self.receivers.give(to);
        if (owner == .other or may_be_part) try self.receivers.lend(to);
    }

    const Operand = struct { value: *const Expr, want: Want = .seen };

    /// They are worked out in this order. Until the last one is done, somebody looks at those before it.
    fn all(self: *Going, operands: []const Operand) Error!void {
        const already_seen = try self.w.arena.alloc(usize, operands.len);
        for (operands, already_seen) |operand, *count| {
            count.* = self.seen.items.len;
            const stays = operand.want != .kept and !borrowing.isSmall(operand.value.type);
            if (stays or operand.value.is == .lend) try self.addUses(operand.value, &self.seen);
        }

        var i = operands.len;
        while (i > 0) {
            i -= 1;
            self.seen.shrinkRetainingCapacity(already_seen[i]);
            try self.value(operands[i].value, operands[i].want);
        }
    }

    fn several(self: *Going, list: []const *const Expr, want: Want) Error!void {
        const operands = try self.w.arena.alloc(Operand, list.len);
        for (list, operands) |each, *operand| operand.* = .{ .value = each, .want = want };
        try self.all(operands);
    }

    fn allBehind(self: *Going, first: Operand, list: []const *const Expr, want: Want) Error!void {
        const operands = try self.w.arena.alloc(Operand, list.len + 1);
        operands[0] = first;
        for (list, operands[1..]) |each, *operand| operand.* = .{ .value = each, .want = want };
        try self.all(operands);
    }

    /// It begins here, or gets something else.
    fn forget(self: *Going, local: *const Local) void {
        var i: usize = 0;
        while (i < self.needed.items.len) {
            if (self.needed.items[i].local == local) _ = self.needed.swapRemove(i) else i += 1;
        }
    }

    /// One field gets something else, and the others stay.
    fn forgetPart(self: *Going, place_: *const Expr, part: Part) Error!void {
        const field = part.field orelse return self.forget(part.local);
        const whole: Part = .{ .local = part.local };
        const is_whole_needed = whole.isIn(self.needed);

        var i: usize = 0;
        while (i < self.needed.items.len) {
            const other = self.needed.items[i];
            const is_covered = other.local == part.local and (is_whole_needed or other.field == field);
            if (is_covered) _ = self.needed.swapRemove(i) else i += 1;
        }
        if (!is_whole_needed) return;
        for (0..place_.is.field.of.type.is.structure.fields.len) |other| {
            if (other != field) try self.addUse(.{ .local = part.local, .field = other }, &self.needed);
        }
    }

    fn addUses(self: *Going, of: *const Expr, to: *Parts) Error!void {
        var uses: Uses = .{ .going = self, .to = to };
        try uses.value(of);
    }

    fn addUse(self: *Going, part: Part, to: *Parts) Error!void {
        const is_copy = !part.local.type.holdsMemory() and !part.local.lent and !self.isShownAfterwards(part.local);
        if (is_copy or part.isIn(to.*)) return;
        try to.append(self.w.arena, part);

        const whole = part.local.part_of orelse return;
        const is_item = std.mem.indexOfScalar(*const Local, self.items.items, part.local) != null;
        const is_shown = borrowing.ownerOf(self.w, whole) != .receiver and statements.howToShow(part.local) == .shown;
        if (is_shown and !is_item) try self.addUses(whole, to);
    }

    fn addAll(self: *Going, parts: Parts) Error!void {
        for (parts.items) |part| if (!part.isIn(self.needed)) try self.needed.append(self.w.arena, part);
    }

    fn copyOf(self: *Going, parts: Parts) Error!Parts {
        return parts.clone(self.w.arena);
    }
};

/// Everything that a value looks at.
const Uses = struct {
    going: *Going,
    to: *Parts,

    pub fn value(self: *Uses, of: *const Expr) Error!void {
        if (self.going.partOf(of)) |part| {
            try self.going.addUse(part, self.to);
            return self.within(of);
        }
        if (!isQuiet(of)) try self.going.addWhatOthersSee(self.to);
        switch (of.is) {
            .before => if (self.going.changed) |place| try self.value(place),
            .function => |function| for (function.uses) |local| try self.going.addUse(.{ .local = local }, self.to),
            else => try inside.ofValue(of, self),
        }
    }

    pub fn block(self: *Uses, of: code.Block) Error!void {
        try inside.ofBlock(of, self);
    }

    fn within(self: *Uses, place: *const Expr) Error!void {
        switch (place.is) {
            .field => |field| try self.within(field.of),
            .item => |item| {
                try self.value(item.at);
                try self.within(item.of);
            },
            else => {},
        }
    }
};

/// Nobody else works while this is worked out, and it looks at no other thing.
fn isQuiet(of: *const Expr) bool {
    return switch (of.is) {
        .whole, .decimal, .text, .letter, .boolean, .null, .before, .constant, .named, .crash => true,
        .local, .field, .case_field, .item, .some, .entry, .as => true,
        .make, .case, .list, .fill, .repeated, .map, .range, .function => true,
        .two, .not, .minus, .flip, .lend, .round, .sqrt, .abs, .convert, .is_case => true,
        .choice, .missing, .there, .failed, .attempt, .match, .questions, .leave => true,
        .join, .call, .call_value, .ask, .held, .inside_state, .in_state, .everyone, .remove, .wait, .together => false,
    };
}

const Collected = struct {
    arena: std.mem.Allocator,
    found: std.ArrayList(*const Expr) = .empty,

    pub fn value(self: *Collected, of: *const Expr) Error!void {
        try self.found.append(self.arena, of);
    }

    pub fn block(_: *Collected, _: code.Block) Error!void {
        unreachable;
    }
};

/// Each round can have the item that it is about.
pub fn givesItems(each: @FieldType(code.Statement, "each")) bool {
    return each.of.type.is == .list and each.locals.len == 1 and !each.lent;
}

/// What stands in brackets or lies deep, or in a field of that.
pub fn isInList(place: *const Expr) bool {
    return switch (place.is) {
        .field => |field| place.isDeep() or isInList(field.of),
        .item => true,
        else => false,
    };
}
