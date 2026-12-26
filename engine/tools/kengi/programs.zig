//! Other programs that this one starts, and ends when it ends itself.
const std = @import("std");
const posix = std.posix;

/// Those that run now. A signal may come at any time, so they are kept where it finds them.
const Running = struct {
    var ids: [64]std.atomic.Value(posix.pid_t) = @splat(.init(0));

    fn add(id: posix.pid_t) *std.atomic.Value(posix.pid_t) {
        for (&ids) |*place| if (place.cmpxchgStrong(0, id, .acq_rel, .monotonic) == null) return place;
        @panic("too many programs at once");
    }

    fn end() void {
        for (&ids) |*place| {
            const id = place.swap(0, .acq_rel);
            if (id != 0) posix.kill(id, .TERM) catch {};
        }
    }

    fn endOnSignal(_: posix.SIG) callconv(.c) void {
        end();
        std.process.exit(1);
    }
};

pub const Said = struct { code: u8, text: []const u8 };

pub const Programs = struct {
    io: std.Io,
    arena: std.mem.Allocator,

    /// Whatever ends us ends them.
    pub fn endWithUs(_: Programs) void {
        const action: posix.Sigaction = .{ .handler = .{ .handler = Running.endOnSignal }, .mask = posix.sigemptyset(), .flags = 0 };
        for ([_]posix.SIG{ .INT, .TERM, .HUP }) |signal| posix.sigaction(signal, &action, null);
    }

    pub fn endAll(_: Programs) void {
        Running.end();
    }

    /// Waits until it has ended, and gives its code.
    pub fn need(self: Programs, words: []const []const u8) !u8 {
        return self.needIn(words, .inherit);
    }

    pub fn needIn(self: Programs, words: []const []const u8, folder: std.process.Child.Cwd) !u8 {
        var program = try self.start(.{ .argv = words, .cwd = folder });
        const place = Running.add(program.id.?);
        const end = try program.wait(self.io);
        place.store(0, .release);
        return codeOf(end);
    }

    /// The same, when nothing can go on without it.
    pub fn must(self: Programs, words: []const []const u8) !void {
        if (try self.need(words) != 0) return error.ProgramFailed;
    }

    /// Goes on beside us. Compilers that watch start programs of their own, so it leads a group that ends as one.
    pub fn accompany(self: Programs, words: []const []const u8) !void {
        const program = try self.start(.{ .argv = words, .stdin = .ignore, .pgid = 0 });
        _ = Running.add(-program.id.?);
    }

    /// Waits until it has ended, and keeps what it said.
    pub fn listen(self: Programs, words: []const []const u8, patience: std.Io.Timeout) !Said {
        const result = std.process.run(self.arena, self.io, .{ .argv = words, .timeout = patience }) catch |why| switch (why) {
            error.Timeout => return .{ .code = 1, .text = "it took too long\n" },
            else => return why,
        };
        return .{ .code = codeOf(result.term), .text = try std.mem.concat(self.arena, u8, &.{ result.stdout, result.stderr }) };
    }

    /// Matches that run at once must not meet, nor those that somebody else has started.
    pub fn port(self: Programs, number: usize) ![]const u8 {
        const first = 30_000 + @mod(std.os.linux.getpid(), 20_000);
        return std.fmt.allocPrint(self.arena, "{d}", .{@as(usize, @intCast(first)) + number});
    }

    fn start(self: Programs, how: std.process.SpawnOptions) !std.process.Child {
        return std.process.spawn(self.io, how) catch |why| {
            std.debug.print("cannot start {s}: {t}\n", .{ how.argv[0], why });
            return error.ProgramFailed;
        };
    }

    fn codeOf(end: std.process.Child.Term) u8 {
        return if (end == .exited) end.exited else 1;
    }
};
