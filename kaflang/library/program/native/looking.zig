//! A thread for each program that runs. It takes what is printed, so that the program never has to stay until somebody
//! reads that, and it notices the end.
const std = @import("std");
const core = @import("core");
const all = @import("all.zig");
const Kept = @import("kept.zig").Kept;
const linux = std.os.linux;
const posix = std.posix;
const Timestamp = std.Io.Timestamp;

/// How long a program has for tidying up before it is ended by force.
const grace: std.Io.Duration = .fromSeconds(2);

pub fn look(kept: *Kept) void {
    leaveSignalsToOthers();
    var looking: Looking = .of(kept);
    while (!looking.hasEnded()) looking.wait();
    looking.finish();
}

/// One of them waits until this thread has seen the end, so it must not be this one.
fn leaveSignalsToOthers() void {
    const none = posix.sigfillset();
    posix.sigprocmask(posix.SIG.BLOCK, &none, null);
}

const Looking = struct {
    kept: *Kept,
    group: posix.pid_t,
    watched: [5]posix.pollfd,
    /// How much of its input it has.
    given_count: usize = 0,
    until: ?Timestamp,
    is_ending: bool = false,
    is_too_late: bool = false,

    // Their places in `watched`.
    const printed = 0;
    const complained = 1;
    const unwanted = 2;
    const life = 3;
    const input = 4;

    fn of(kept: *Kept) Looking {
        const group = kept.group.load(.monotonic);
        const life_of: posix.fd_t = @bitCast(@as(u32, @truncate(linux.pidfd_open(group, 0))));
        if (life_of < 0) @panic("this system does not tell when a program ends");
        const files = [_]posix.fd_t{ fileOf(kept.child.stdout), fileOf(kept.child.stderr), kept.unwanted, life_of, fileOf(kept.child.stdin) };

        var looking: Looking = .{ .kept = kept, .group = group, .watched = undefined, .until = null };
        for (files, &looking.watched) |file, *to| to.* = .{ .fd = file, .events = posix.POLL.IN, .revents = 0 };
        looking.watched[input].events = posix.POLL.OUT;
        if (kept.child.stdin != null) neverStay(looking.watched[input].fd);
        if (kept.patience) |seconds| looking.until = now().addDuration(.fromNanoseconds(@round(seconds * std.time.ns_per_s)));
        return looking;
    }

    /// Nobody watches a file below 0.
    fn fileOf(pipe: ?std.Io.File) posix.fd_t {
        return if (pipe) |file| file.handle else -1;
    }

    /// Writing gives up when the pipe is full, because somebody has to read what comes back too.
    fn neverStay(file: posix.fd_t) void {
        const flags = linux.fcntl(file, posix.F.GETFL, 0);
        _ = linux.fcntl(file, posix.F.SETFL, flags | @as(u32, @bitCast(posix.O{ .NONBLOCK = true })));
    }

    fn hasEnded(self: *const Looking) bool {
        return self.watched[life].revents != 0;
    }

    fn wait(self: *Looking) void {
        const count = posix.poll(&self.watched, self.timeLeft()) catch return;
        if (count == 0) return self.timeIsOver();
        for ([_]usize{ printed, complained }) |which| if (self.watched[which].revents != 0) self.take(which);
        if (self.watched[input].revents != 0) self.give();
        if (self.watched[unwanted].revents != 0) self.stop();
    }

    /// More of its input. When that ends, or it wants no more, the pipe is closed.
    fn give(self: *Looking) void {
        const rest = self.kept.input[self.given_count..];
        const count = linux.write(self.watched[input].fd, rest.ptr, rest.len);
        switch (linux.errno(count)) {
            .SUCCESS => self.given_count += count,
            .AGAIN, .INTR => return,
            else => self.given_count = self.kept.input.len,
        }
        if (self.given_count < self.kept.input.len) return;
        self.watched[input].fd = -1;
        self.kept.child.stdin.?.close(core.io.*);
        self.kept.child.stdin = null;
    }

    fn timeLeft(self: *const Looking) i32 {
        const until = self.until orelse return -1;
        const left = now().durationTo(until).toMilliseconds();
        return @intCast(std.math.clamp(left + 1, 0, std.math.maxInt(i32)));
    }

    fn timeIsOver(self: *Looking) void {
        const until = self.until orelse return;
        if (now().nanoseconds < until.nanoseconds) return;
        if (self.is_ending) {
            self.until = null;
            return self.signal(.KILL);
        }
        self.is_too_late = true;
        self.stop();
    }

    fn stop(self: *Looking) void {
        self.watched[unwanted].fd = -1;
        self.watched[unwanted].revents = 0;
        self.is_ending = true;
        self.until = now().addDuration(grace);
        self.signal(.TERM);
    }

    fn signal(self: *const Looking, which: posix.SIG) void {
        posix.kill(-self.group, which) catch {};
    }

    /// Whatever stands in the pipe now. Nobody watches it any more after its end.
    fn take(self: *Looking, which: usize) void {
        var some: [1 << 16]u8 = undefined;
        const count = posix.read(self.watched[which].fd, &some) catch 0;
        if (count == 0) {
            self.watched[which].fd = -1;
            return;
        }
        self.kept.mutex.lockUncancelable(core.io.*);
        defer self.kept.mutex.unlock(core.io.*);
        const to = if (which == printed) &self.kept.printed else &self.kept.complained;
        to.appendSlice(core.lasting, some[0..count]) catch @panic("there is no memory left");
        self.kept.news.broadcast(core.io.*);
    }

    fn finish(self: *Looking) void {
        // What it has started and left behind goes too, but only when somebody wanted it to end.
        if (self.is_ending or all.must_end.load(.acquire)) self.signal(.KILL);
        self.kept.group.store(0, .release);
        self.takeRest();
        _ = linux.close(self.watched[life].fd);
        const end = self.kept.child.wait(core.io.*) catch @panic("a program ended, and nobody knows how");

        self.kept.mutex.lockUncancelable(core.io.*);
        defer self.kept.mutex.unlock(core.io.*);
        self.kept.end = .{ .code = codeOf(end), .is_too_late = self.is_too_late };
        self.kept.news.broadcast(core.io.*);
    }

    /// Others may have the pipe too and never close it, so this only takes what is there.
    fn takeRest(self: *Looking) void {
        const most = 64;
        for ([_]usize{ printed, complained }) |which| for (0..most) |_| {
            const only = self.watched[which .. which + 1];
            if (only[0].fd < 0) break;
            const count = posix.poll(only, 0) catch break;
            if (count == 0) break;
            self.take(which);
        };
    }

    fn codeOf(end: std.process.Child.Term) i64 {
        return switch (end) {
            .exited => |code| code,
            .signal, .stopped => |which| 128 + @as(i64, @backingInt(which)),
            .unknown => 255,
        };
    }

    fn now() Timestamp {
        return .now(core.io.*, .awake);
    }
};
