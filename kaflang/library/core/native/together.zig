//! Several at work at the same time, for `wait (a(), b())` and `mapTogether`. All of them are on one thread, and one goes on while the
//! others stay for something slow.
const std = @import("std");
const list = @import("list.zig");
const moments = @import("moments.zig");
const owning = @import("owning.zig");
const process = @import("process.zig");
const result = @import("result.zig");
const turns = @import("turns.zig");
const Good = result.Good;
const mayFail = result.mayFail;

/// Somebody who helps the one that stays until all of them have finished.
const Help = struct {
    turn: turns.Turn = .{ .take = take },
    helped: *turns.Worker = undefined,
    /// How many of them have not finished yet.
    left: *usize = undefined,
    work: *const fn (*Help) void,

    fn begin(self: *Help, left: *usize) void {
        self.helped = turns.now;
        self.left = left;
        turns.ready.add(&self.turn);
    }

    fn take(turn: *turns.Turn) void {
        const self: *Help = @fieldParentPtr("turn", turn);
        const helper = turns.now;
        const helped = self.helped;
        helper.next_helper = helped.helpers;
        helped.helpers = helper;
        helper.knows = if (helped.knows) |known| moments.join(known) else moments.begin();

        self.work(self);

        moments.finish(helper.knows.?);
        helper.knows = null;
        var place = &helped.helpers;
        while (place.*.? != helper) place = &place.*.?.next_helper;
        place.* = helper.next_helper;

        self.left.* -= 1;
        if (self.left.* == 0) turns.ready.add(&helped.turn);
    }
};

/// Runs each of the functions, and gives what each of them gives.
pub fn together(functions: anytype) Answers(@TypeOf(functions)) {
    var answers: Answers(@TypeOf(functions)) = undefined;
    if (!turns.is_slow) {
        inline for (functions, 0..) |function, i| answers[i] = function.run(.{});
        return answers;
    }

    var parts: Parts(@TypeOf(functions)) = undefined;
    var left: usize = parts.len;
    inline for (&parts, functions) |*part, function| {
        part.* = .{ .function = function };
        part.help.begin(&left);
    }
    turns.stay();
    inline for (&parts, 0..) |*part, i| answers[i] = part.answer;
    return answers;
}

/// A tuple of what they give.
fn Answers(comptime Functions: type) type {
    const functions = @typeInfo(Functions).@"struct".field_types;
    var types: [functions.len]type = undefined;
    for (functions, &types) |Function, *Answer| Answer.* = Function.Gives;
    return @Tuple(&types);
}

fn Parts(comptime Functions: type) type {
    const functions = @typeInfo(Functions).@"struct".field_types;
    var types: [functions.len]type = undefined;
    for (functions, &types) |Function, *To| To.* = Part(Function);
    return @Tuple(&types);
}

fn Part(comptime Function: type) type {
    return struct {
        help: Help = .{ .work = work },
        function: Function,
        answer: Function.Gives = undefined,

        fn work(help: *Help) void {
            const self: *@This() = @fieldParentPtr("help", help);
            self.answer = self.function.run(.{});
        }
    };
}

/// All values side by side, or the first mistake. `Whole` is a tuple, nothing, or one of these that may fail.
pub fn allGood(comptime Whole: type, answers: anytype) Whole {
    var all = answers;
    var good: Good(Whole) = undefined;
    inline for (&all, 0..) |*answer, i| {
        const may_be_bad = comptime mayFail(@TypeOf(answer.*));
        if (may_be_bad and answer.* == .bad) {
            const why = owning.take(&answer.bad);
            owning.drop(&all);
            return .{ .bad = why };
        }
        if (Good(Whole) != void) good[i] = if (may_be_bad) answer.good else answer.*;
    }
    return if (comptime mayFail(Whole)) .{ .good = good } else good;
}

/// What `map` gives, which fails when `change` does.
pub fn Mapped(comptime Change: type) type {
    return result.Through(list.List(Good(Change.Gives)), Change);
}

/// `change` of each item, in the order of the items. No more are begun once one of them has failed.
pub fn map(items: anytype, change: anytype, at_most: ?i64) Mapped(@TypeOf(change)) {
    const Work = Mapping(@TypeOf(items), @TypeOf(change));
    var work: Work = .{ .items = items, .change = change, .answers = process.space(@TypeOf(change).Gives, items.len) };
    defer process.giveBack(@TypeOf(change).Gives, work.answers);

    const count = @min(items.len, howMany(at_most));
    if (turns.is_slow and count > 1) work.share(count) else work.goOn();
    return work.finished();
}

fn howMany(at_most: ?i64) usize {
    const wanted = at_most orelse return std.Thread.getCpuCount() catch 1;
    if (wanted < 1) @panic("atMost has to be at least 1, or nobody works");
    return @intCast(wanted);
}

fn Mapping(comptime Items: type, comptime Change: type) type {
    return struct {
        items: Items,
        change: Change,
        /// Of all that are begun.
        answers: []Change.Gives,
        begun_count: usize = 0,
        has_failed: bool = false,

        const Self = @This();
        const may_fail = mayFail(Change.Gives);
        const Hand = struct { help: Help = .{ .work = work }, all: *Self };

        fn share(self: *Self, count: usize) void {
            const hands = process.space(Hand, count);
            defer process.giveBack(Hand, hands);
            var left = count;
            for (hands) |*hand| {
                hand.* = .{ .all = self };
                hand.help.begin(&left);
            }
            turns.stay();
        }

        fn work(help: *Help) void {
            const hand: *Hand = @fieldParentPtr("help", help);
            hand.all.goOn();
        }

        /// Takes the next one until there are none.
        fn goOn(self: *Self) void {
            while (self.begun_count < self.items.len and !self.has_failed) {
                const at = self.begun_count;
                self.begun_count += 1;
                self.answers[at] = self.change.run(.{self.items[at]});
                if (may_fail and self.answers[at] == .bad) self.has_failed = true;
            }
        }

        /// The first mistake is that of the earliest item, whoever was quicker.
        fn finished(self: *Self) Mapped(Change) {
            const answers = self.answers[0..self.begun_count];
            if (may_fail and self.has_failed) for (answers) |*answer| if (answer.* == .bad) {
                const why = owning.take(&answer.bad);
                for (answers) |*each| owning.drop(each);
                return .{ .bad = why };
            };
            var all: list.List(Good(Change.Gives)) = .empty(answers.len);
            for (answers) |answer| all.append(if (may_fail) answer.good else answer);
            return result.good(Mapped(Change), all);
        }
    };
}
