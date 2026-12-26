//! Who does something, and who comes next. All code in kaflang runs on one thread. Whoever begins goes on until the end, or
//! until it has to wait for something slow. Then its stack stays as it is, and the next one goes on with another stack.
const std = @import("std");
const program = @import("root");
const Stack = @import("stack.zig").Stack;
const moments = @import("moments.zig");
const outside = @import("outside.zig");
const owning = @import("owning.zig");
const process = @import("process.zig");
const things = @import("things.zig");
const Moment = moments.Moment;

/// Whether there is anything slow in this program. Without it nobody ever leaves in the middle.
pub const is_slow = @hasDecl(program, "waits_for_something_slow");

/// Something that happens when its turn has come.
pub const Turn = struct {
    next: ?*Turn = null,
    take: *const fn (*Turn) void,
};

/// First come, first served.
pub const Line = struct {
    first: ?*Turn = null,
    last: ?*Turn = null,

    pub fn add(self: *Line, turn: *Turn) void {
        turn.next = null;
        if (self.last) |last| last.next = turn else self.first = turn;
        self.last = turn;
    }

    pub fn addFirst(self: *Line, turn: *Turn) void {
        turn.next = self.first;
        if (self.first == null) self.last = turn;
        self.first = turn;
    }

    pub fn next(self: *Line) ?*Turn {
        const turn = self.first orelse return null;
        self.first = turn.next;
        if (self.first == null) self.last = null;
        return turn;
    }
};

/// Whoever is ready to go on.
pub var ready: Line = .{};

/// Somebody who does something, and a stack to do it on.
pub const Worker = struct {
    turn: Turn = .{ .take = goOn },
    /// In the middle of something. What is sent meanwhile arrives later.
    is_working: bool = false,
    /// What was removed since then is still there for it.
    knows: ?Moment = null,
    /// It stays until it is let in there.
    waits_for: ?*things.Header = null,
    /// These have to finish before it goes on.
    helpers: ?*Worker = null,
    /// Another one who helps the same.
    next_helper: ?*Worker = null,

    /// The one of `main` was there before.
    stack: Stack = .{},
    next_idle: ?*Worker = null,

    /// Whether `other` cannot go on before this one has finished.
    fn holdsUp(self: *Worker, other: *Worker) bool {
        if (self == other) return true;
        if (other.waits_for) |header| if (header.at_work) |busy| if (self.holdsUp(busy)) return true;
        var helper = other.helpers;
        while (helper) |each| : (helper = each.next_helper) if (self.holdsUp(each)) return true;
        return false;
    }

    /// It would never get in there.
    pub fn isNeededIn(self: *Worker, header: *const things.Header) bool {
        const busy = header.at_work orelse return false;
        return self.holdsUp(busy);
    }
};

/// The one that `main` runs on.
var beginner: Worker = .{};
/// Whoever is running.
pub var now: *Worker = &beginner;

const Beginner = enum {
    /// It runs, or stays for an answer.
    busy,
    /// It has sent something, and goes on as soon as nobody else can.
    may_go_on,
    /// `main` is over, and the program ends when nobody waits any more.
    at_the_end,
};
var beginner_is: Beginner = .busy;

/// Whoever is in the middle of something and stays.
var staying_count: usize = 0;

/// Whether somebody else could do something, if this one stayed.
pub fn othersCould() bool {
    return is_slow and (ready.first != null or staying_count > 0 or beginner_is == .may_go_on);
}

/// Runs everything that was sent, and what follows from it.
pub fn letOthersWork() void {
    if (ready.first == null) return;
    if (is_slow) return leaveBeginner(.may_go_on);

    now.is_working = true;
    defer now.is_working = false;
    while (ready.next()) |turn| turn.take(turn);
}

/// `main` is over.
pub fn finishAll() void {
    if (is_slow and othersCould()) leaveBeginner(.at_the_end);
}

/// Nobody stays on the stack of `main`, so it can always go on.
fn leaveBeginner(how: Beginner) void {
    beginner_is = how;
    changeTo(idle.next() orelse newWorker());
    beginner_is = .busy;
}

/// Others go on until somebody gives this one its turn.
pub fn stay() void {
    staying_count += 1;
    changeTo(idle.next() orelse newWorker());
    staying_count -= 1;
}

fn goOn(turn: *Turn) void {
    const worker: *Worker = @fieldParentPtr("turn", turn);
    idle.add(now);
    changeTo(worker);
}

/// What everybody does who has nothing else to do.
fn work() noreturn {
    while (true) {
        outside.look();
        if (ready.next()) |turn| {
            turn.take(turn);
        } else if (beginner_is == .may_go_on or (beginner_is == .at_the_end and staying_count == 0)) {
            idle.add(now);
            changeTo(&beginner);
        } else outside.stay();
    }
}

fn changeTo(worker: *Worker) void {
    const before = now;
    now = worker;
    before.stack.changeTo(&worker.stack);
    idle.giveBackTooMany();
}

/// Stacks that nobody needs now.
const Idle = struct {
    first: ?*Worker = null,
    count: usize = 0,

    /// They are made again quickly.
    const most = 64;

    fn add(self: *Idle, worker: *Worker) void {
        worker.next_idle = self.first;
        self.first = worker;
        self.count += 1;
    }

    fn next(self: *Idle) ?*Worker {
        const worker = self.first orelse return null;
        self.first = worker.next_idle;
        self.count -= 1;
        return worker;
    }

    /// Nobody can give back the stack that it stands on, so this is done by whoever comes next.
    fn giveBackTooMany(self: *Idle) void {
        if (self.count > most) giveBack(self.next().?);
    }
};
var idle: Idle = .{};

/// It stands at the upper end of its own stack.
fn newWorker() *Worker {
    const worker: *Worker = Stack.new(Worker, begin);
    worker.is_working = true;
    return worker;
}

fn giveBack(worker: *Worker) void {
    worker.stack.giveBack();
}

fn begin() callconv(.c) noreturn {
    idle.giveBackTooMany();
    work();
}

/// For whoever watches the memory. Everybody has finished.
pub fn end() void {
    while (idle.next()) |worker| giveBack(worker);
}

/// Runs each of the functions, all at the same time, and gives what each of them gives.
pub fn together(functions: anytype) Answers(@TypeOf(functions)) {
    var answers: Answers(@TypeOf(functions)) = undefined;
    if (!is_slow) {
        inline for (functions, 0..) |function, i| answers[i] = function.run(.{});
        return answers;
    }

    // What Zig knows already has no place that somebody else could look at.
    var all: @Tuple(@typeInfo(@TypeOf(functions)).@"struct".field_types) = functions;
    var left: usize = functions.len;
    var helps: [functions.len]Help = undefined;
    inline for (&helps, functions, 0..) |*help, function, i| {
        help.* = .{ .of = now, .left = &left, .run = Running(@TypeOf(function)).run, .function = @ptrCast(&all[i]), .answer = @ptrCast(&answers[i]) };
        ready.add(&help.turn);
    }
    stay();
    return answers;
}

/// A tuple of what they give.
fn Answers(comptime Functions: type) type {
    const functions = @typeInfo(Functions).@"struct".field_types;
    var types: [functions.len]type = undefined;
    for (functions, &types) |Function, *Answer| Answer.* = Function.Gives;
    return @Tuple(&types);
}

fn Running(comptime Function: type) type {
    return struct {
        fn run(function: *const anyopaque, answer: *anyopaque) void {
            const known: *const Function = @ptrCast(@alignCast(function));
            const place: *Function.Gives = @ptrCast(@alignCast(answer));
            place.* = known.run(.{});
        }
    };
}

/// One of several things that somebody waits for at the same time.
const Help = struct {
    turn: Turn = .{ .take = take },
    of: *Worker,
    left: *usize,
    run: *const fn (*const anyopaque, *anyopaque) void,
    function: *const anyopaque,
    answer: *anyopaque,

    fn take(turn: *Turn) void {
        const self: *Help = @fieldParentPtr("turn", turn);
        const helper = now;
        const helped = self.of;
        helper.next_helper = helped.helpers;
        helped.helpers = helper;
        helper.knows = if (helped.knows) |known| moments.join(known) else moments.begin();

        self.run(self.function, self.answer);

        moments.finish(helper.knows.?);
        helper.knows = null;
        var place = &helped.helpers;
        while (place.*.? != helper) place = &place.*.?.next_helper;
        place.* = helper.next_helper;

        self.left.* -= 1;
        if (self.left.* == 0) ready.add(&helped.turn);
    }
};

/// All values side by side, or the first mistake. `Whole` is a tuple, nothing, or one of these that may fail.
pub fn allGood(comptime Whole: type, answers: anytype) Whole {
    const may_fail = comptime mayFail(Whole);
    const Good = if (may_fail) @FieldType(Whole, "good") else Whole;
    var all = answers;
    var good: Good = undefined;
    inline for (&all, 0..) |*answer, i| {
        const may_be_bad = comptime mayFail(@TypeOf(answer.*));
        if (may_be_bad and answer.* == .bad) {
            const why = owning.take(&answer.bad);
            owning.drop(&all);
            return .{ .bad = why };
        }
        if (Good != void) good[i] = if (may_be_bad) answer.good else answer.*;
    }
    return if (may_fail) .{ .good = good } else good;
}

/// Whether it is what a function gives that may fail.
pub fn mayFail(comptime Given: type) bool {
    return @typeInfo(Given) == .@"union" and @hasDecl(Given, "is_result");
}
