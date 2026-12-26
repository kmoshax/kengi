//! A few threads that work in the background, for whoever must not wait. One thread gives the jobs and fetches them when they are
//! done. The threads take the most urgent one first.
const std = @import("std");
const Io = std.Io;

pub const Beside = @import("beside.zig").Beside;
pub const Together = @import("team.zig").Together;

/// A `Job` holds what it takes and what comes out, and has a function `do(*Job)`.
pub fn Crew(comptime Job: type) type {
    return struct {
        const Self = @This();

        const State = enum(u32) { free, waiting, running, done };
        const Place = struct {
            job: Job,
            state: std.atomic.Value(State) = .init(.free),
            /// The lowest number is the most urgent.
            urgency: std.atomic.Value(u32) = .init(0),
        };

        io: Io,
        places: []Place,
        threads: []std.Thread,
        /// Goes up when there is something new to do.
        bell: std.atomic.Value(u32) = .init(0),
        ends: std.atomic.Value(bool) = .init(false),

        /// Every job begins as a copy of `first`. The threads know the crew by its address, so it never moves.
        pub fn create(gpa: std.mem.Allocator, io: Io, thread_count: usize, job_count: usize, first: Job) !*Self {
            const self = try gpa.create(Self);
            self.* = .{ .io = io, .places = try gpa.alloc(Place, job_count), .threads = try gpa.alloc(std.Thread, thread_count) };
            for (self.places) |*place| place.* = .{ .job = first };
            for (self.threads) |*thread| thread.* = try std.Thread.spawn(.{}, work, .{self});
            return self;
        }

        /// Waits for what is running. After this only `destroy` may follow.
        pub fn stop(self: *Self) void {
            self.ends.store(true, .release);
            self.ring();
            for (self.threads) |thread| thread.join();
        }

        pub fn destroy(self: *Self, gpa: std.mem.Allocator) void {
            gpa.free(self.threads);
            gpa.free(self.places);
            gpa.destroy(self);
        }

        /// A job to fill and give. Nothing when all are in use.
        pub fn idle(self: *Self) ?*Job {
            for (self.places) |*place| if (place.state.load(.acquire) == .free) return &place.job;
            return null;
        }

        pub fn give(self: *Self, job: *Job, urgency: u32) void {
            const place = placeOf(job);
            place.urgency.store(urgency, .monotonic);
            place.state.store(.waiting, .release);
            self.ring();
        }

        /// Forgets what nobody has begun yet.
        pub fn takeBack(self: *Self) void {
            for (self.places) |*place| _ = place.state.cmpxchgStrong(.waiting, .free, .acquire, .monotonic);
        }

        /// A job that is done. It stays until `release`.
        pub fn finished(self: *Self) ?*Job {
            for (self.places) |*place| if (place.state.load(.acquire) == .done) return &place.job;
            return null;
        }

        pub fn release(_: *Self, job: *Job) void {
            placeOf(job).state.store(.free, .release);
        }

        /// The next job after `last` that is neither free nor fetched.
        pub fn next(self: *Self, last: ?*const Job) ?*const Job {
            const first = if (last) |job| (@intFromPtr(placeOf(@constCast(job))) - @intFromPtr(self.places.ptr)) / @sizeOf(Place) + 1 else 0;
            for (self.places[first..]) |*place| if (place.state.load(.acquire) != .free) return &place.job;
            return null;
        }

        fn placeOf(job: *Job) *Place {
            return @alignCast(@fieldParentPtr("job", job));
        }

        fn ring(self: *Self) void {
            _ = self.bell.fetchAdd(1, .release);
            self.io.futexWake(u32, &self.bell.raw, @intCast(self.threads.len));
        }

        fn work(self: *Self) void {
            while (!self.ends.load(.acquire)) {
                const heard = self.bell.load(.acquire);
                const place = self.mostUrgent() orelse {
                    self.io.futexWaitUncancelable(u32, &self.bell.raw, heard);
                    continue;
                };
                const is_ours = place.state.cmpxchgStrong(.waiting, .running, .acquire, .monotonic) == null;
                if (!is_ours) continue;
                place.job.do();
                place.state.store(.done, .release);
            }
        }

        fn mostUrgent(self: *Self) ?*Place {
            var best: ?*Place = null;
            for (self.places) |*place| {
                if (place.state.load(.acquire) != .waiting) continue;
                const is_better = if (best) |known| place.urgency.load(.monotonic) < known.urgency.load(.monotonic) else true;
                if (is_better) best = place;
            }
            return best;
        }
    };
}
