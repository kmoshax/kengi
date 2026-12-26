//! What takes long: a disk, another program, or time itself. Other threads wait for that, and they know nothing of kaflang.
//! What they found out is handed over here.
const std = @import("std");
const process = @import("process.zig");
const tiny = @import("tiny.zig");
const turns = @import("turns.zig");
const Line = turns.Line;
const Turn = turns.Turn;

/// Runs a function of Zig on another thread, and stays for what it gives. Others go on meanwhile, so what it is given has
/// to stay as it is, and it must not touch anything that kaflang holds.
pub fn elsewhere(function: anytype, given: anytype) Given(@TypeOf(function)) {
    return onAnother(.works, function, given);
}

/// The same for one that only waits for somebody else, perhaps for hours. It holds up nobody.
pub fn beside(function: anytype, given: anytype) Given(@TypeOf(function)) {
    return onAnother(.waits, function, given);
}

fn onAnother(comptime does: Does, function: anytype, given: anytype) Given(@TypeOf(function)) {
    // Another thread would only cost time. Whoever reads along sees everything that was said before.
    if (!turns.othersCould()) {
        process.flush();
        return @call(.auto, function, given);
    }

    const Known = struct {
        job: Job = .{ .run = run },
        given: @TypeOf(given),
        answer: Given(@TypeOf(function)) = undefined,

        fn run(job: *Job) void {
            const self: *@This() = @fieldParentPtr("job", job);
            self.answer = @call(.auto, function, self.given);
        }
    };
    var known: Known = .{ .given = given };
    known.job.worker = turns.now;
    jobs.begin(&known.job, does);
    turns.stay();
    jobs.finished(does);
    return known.answer;
}

const Does = enum { works, waits };

fn Given(comptime Function: type) type {
    return @typeInfo(Function).@"fn".return_type.?;
}

const Job = struct {
    /// Where it stands while no thread is free.
    turn: Turn = .{ .take = undefined },
    worker: *turns.Worker = undefined,
    run: *const fn (*Job) void,
};

const Jobs = struct {
    group: std.Io.Group = .init,
    working_count: usize = 0,
    waiting_count: usize = 0,
    line: Line = .{},

    /// More at once would not make a disk faster.
    const most = 64;

    fn begin(self: *Jobs, job: *Job, does: Does) void {
        if (does == .works and self.working_count == most) return self.line.add(&job.turn);
        self.countOf(does).* += 1;
        self.group.concurrent(process.io, onThread, .{job}) catch @panic("there is no thread left for something slow");
    }

    fn finished(self: *Jobs, does: Does) void {
        self.countOf(does).* -= 1;
        if (does == .waits) return;
        const turn = self.line.next() orelse return;
        self.begin(@fieldParentPtr("turn", turn), .works);
    }

    fn countOf(self: *Jobs, does: Does) *usize {
        return if (does == .works) &self.working_count else &self.waiting_count;
    }

    fn anyRuns(self: *const Jobs) bool {
        return self.working_count + self.waiting_count > 0;
    }
};
var jobs: Jobs = .{};

fn onThread(job: *Job) void {
    tiny.countAsNothing();
    job.run(job);
    process.giveScratchBack();
    answered.add(&job.worker.turn);
}

/// Filled by other threads, the last one first.
const Answered = struct {
    last: std.atomic.Value(?*Turn) = .init(null),
    /// Changes with each of them, so that whoever sleeps wakes up.
    count: std.atomic.Value(u32) = .init(0),

    fn add(self: *Answered, turn: *Turn) void {
        var last = self.last.load(.monotonic);
        while (true) {
            turn.next = last;
            last = self.last.cmpxchgWeak(last, turn, .release, .monotonic) orelse break;
        }
        _ = self.count.fetchAdd(1, .release);
        process.io.futexWake(u32, &self.count.raw, 1);
    }

    /// In the order in which they came.
    fn takeAll(self: *Answered) void {
        if (self.last.load(.monotonic) == null) return;
        var next = self.last.swap(null, .acquire);
        var first: ?*Turn = null;
        while (next) |turn| {
            next = turn.next;
            turn.next = first;
            first = turn;
        }
        while (first) |turn| {
            first = turn.next;
            turns.ready.add(turn);
        }
    }
};
var answered: Answered = .{};

/// Stays for some time.
pub fn sleep(seconds: f64) void {
    const time: std.Io.Duration = .fromNanoseconds(@round(@max(0, seconds) * std.time.ns_per_s));
    if (!turns.othersCould()) {
        process.flush();
        return process.io.sleep(time, clock) catch {};
    }
    const until = timeNow().addDuration(time);
    sleepers.push(process.lasting, .{ .until = until, .number = sleeper_count, .worker = turns.now }) catch @panic("there is no memory left");
    sleeper_count += 1;
    turns.stay();
}

const clock: std.Io.Clock = .awake;

fn timeNow() std.Io.Timestamp {
    return clock.now(process.io);
}

const Sleeper = struct {
    until: std.Io.Timestamp,
    /// Of two that wake up at the same time, the first one comes first.
    number: u64,
    worker: *turns.Worker,

    fn order(_: void, one: Sleeper, other: Sleeper) std.math.Order {
        const by_time = std.math.order(one.until.nanoseconds, other.until.nanoseconds);
        return if (by_time == .eq) std.math.order(one.number, other.number) else by_time;
    }
};
var sleepers: std.PriorityQueue(Sleeper, void, Sleeper.order) = .empty;
var sleeper_count: u64 = 0;

fn wakeSleepers() void {
    const now = timeNow();
    while (sleepers.peek()) |sleeper| {
        if (sleeper.until.nanoseconds > now.nanoseconds) return;
        turns.ready.add(&sleepers.pop().?.worker.turn);
    }
}

var look_count: u8 = 0;

/// Whether somebody outside has finished. Asking for the time takes longer, so that is only done now and then.
pub fn look() void {
    if (jobs.anyRuns()) answered.takeAll();
    look_count +%= 1;
    if (look_count == 0 and sleepers.items.len > 0) wakeSleepers();
}

/// Nobody has anything to do until something comes from outside.
pub fn stay() void {
    const count = answered.count.load(.acquire);
    answered.takeAll();
    if (sleepers.items.len > 0) wakeSleepers();
    if (turns.ready.first != null) return;

    const has_nobody = !jobs.anyRuns() and sleepers.items.len == 0;
    if (has_nobody) @panic("those who are left wait for each other, and would wait forever");

    process.flush();
    const until: std.Io.Timeout = if (sleepers.peek()) |sleeper| .{ .deadline = .{ .raw = sleeper.until, .clock = clock } } else .none;
    process.io.futexWaitTimeout(u32, &answered.count.raw, count, until) catch {};
}

/// For whoever watches the memory.
pub fn end() void {
    jobs.group.await(process.io) catch {};
    sleepers.deinit(process.lasting);
}
