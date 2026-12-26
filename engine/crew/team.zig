//! A few threads that work together with whoever asks, who comes back when everything is done.
const std = @import("std");
const Io = std.Io;

/// What everybody does at the same time.
const Task = *const fn (with: *anyopaque) callconv(.c) void;

/// A few threads and whoever asks. A part of the program that is compiled by itself can ask too, but only the others can `begin`.
pub const Together = struct {
    team: *anyopaque,
    run: *const fn (team: *anyopaque, do: Task, with: *anyopaque) callconv(.c) void,

    pub fn begin(gpa: std.mem.Allocator, io: Io, helpers: usize) !Together {
        return .{ .team = try Team.create(gpa, io, helpers), .run = Team.run };
    }

    pub fn end(self: Together, gpa: std.mem.Allocator) void {
        Team.of(self.team).destroy(gpa);
    }

    /// Does `job(with, number)` once for every number below `count`, in any order. Two jobs must not write to the same place.
    pub fn each(self: Together, count: usize, with: anytype, comptime job: fn (@TypeOf(with), usize) void) void {
        const Work = struct {
            with: @TypeOf(with),
            count: usize,
            next: std.atomic.Value(usize) = .init(0),

            fn help(raw: *anyopaque) callconv(.c) void {
                const work: *@This() = @ptrCast(@alignCast(raw));
                while (true) {
                    const number = work.next.fetchAdd(1, .monotonic);
                    if (number >= work.count) return;
                    job(work.with, number);
                }
            }
        };
        var all: Work = .{ .with = with, .count = count };
        self.run(self.team, Work.help, &all);
    }
};

const Team = struct {
    io: Io,
    threads: []std.Thread,
    do: Task = undefined,
    with: *anyopaque = undefined,
    /// Goes up when there is something new to do.
    bell: std.atomic.Value(u32) = .init(0),
    /// How many are not done yet.
    busy: std.atomic.Value(u32) = .init(0),
    ends: std.atomic.Value(bool) = .init(false),

    /// The threads know the team by its address, so it never moves.
    fn create(gpa: std.mem.Allocator, io: Io, thread_count: usize) !*Team {
        const self = try gpa.create(Team);
        errdefer gpa.destroy(self);
        self.* = .{ .io = io, .threads = try gpa.alloc(std.Thread, thread_count) };
        errdefer gpa.free(self.threads);

        for (self.threads, 0..) |*thread, begun| {
            thread.* = std.Thread.spawn(.{}, wait, .{self}) catch |reason| {
                self.stop(begun);
                return reason;
            };
        }
        return self;
    }

    fn destroy(self: *Team, gpa: std.mem.Allocator) void {
        self.stop(self.threads.len);
        gpa.free(self.threads);
        gpa.destroy(self);
    }

    fn of(raw: *anyopaque) *Team {
        return @ptrCast(@alignCast(raw));
    }

    fn stop(self: *Team, begun: usize) void {
        self.ends.store(true, .release);
        self.ring();
        for (self.threads[0..begun]) |thread| thread.join();
    }

    fn run(raw: *anyopaque, do: Task, with: *anyopaque) callconv(.c) void {
        const self = of(raw);
        self.do = do;
        self.with = with;
        self.busy.store(@intCast(self.threads.len), .monotonic);
        self.ring();
        do(with);

        while (true) {
            const busy = self.busy.load(.acquire);
            if (busy == 0) return;
            self.io.futexWaitUncancelable(u32, &self.busy.raw, busy);
        }
    }

    fn ring(self: *Team) void {
        _ = self.bell.fetchAdd(1, .release);
        self.io.futexWake(u32, &self.bell.raw, @intCast(self.threads.len));
    }

    fn wait(self: *Team) void {
        var heard: u32 = 0;
        while (true) {
            while (self.bell.load(.acquire) == heard) self.io.futexWaitUncancelable(u32, &self.bell.raw, heard);
            heard +%= 1;
            if (self.ends.load(.acquire)) return;

            self.do(self.with);
            const is_last = self.busy.fetchSub(1, .release) == 1;
            if (is_last) self.io.futexWake(u32, &self.busy.raw, 1);
        }
    }
};
