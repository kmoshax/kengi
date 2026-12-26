//! A server on this computer, for whoever plays alone or lets others in. It is a program of its own that ends with us.
const std = @import("std");
const net = @import("network");
const posix = std.posix;

pub const Neighbour = struct {
    io: std.Io,
    program: std.process.Child,
    /// What it has said so far.
    room: [4096]u8 = undefined,
    length: usize = 0,

    /// The first word is the program, and the others are what it has to know.
    pub fn start(io: std.Io, words: []const []const u8) !Neighbour {
        const program = std.process.spawn(io, .{ .argv = words, .stdout = .pipe }) catch |reason| {
            std.log.err("cannot start the server {s}: {t}", .{ words[0], reason });
            return reason;
        };
        return .{ .io = io, .program = program };
    }

    /// Waits until it has saved what it has to.
    pub fn end(self: *Neighbour) void {
        self.program.kill(self.io);
    }

    /// The file of the level that is played, or no text in a game without levels. The server says it at once.
    pub fn level(self: *Neighbour) ![]const u8 {
        const as_long_as_it_takes = -1;
        while (true) return self.said(.level) orelse {
            try self.listen(as_long_as_it_takes);
            continue;
        };
    }

    /// Nothing until somebody can join.
    pub fn address(self: *Neighbour) !?net.Address {
        try self.listen(0);
        const port = self.said(.port) orelse return null;
        return .{ .ip4 = .loopback(try std.fmt.parseInt(u16, port, 10)) };
    }

    /// Takes what it has said since the last time. When that is nothing, it waits so many milliseconds.
    fn listen(self: *Neighbour, patience: i32) !void {
        const pipe = self.program.stdout.?.handle;
        var waiting = [_]posix.pollfd{.{ .fd = pipe, .events = posix.POLL.IN, .revents = 0 }};
        if (try posix.poll(&waiting, patience) == 0) return;
        if (self.length == self.room.len) return error.ServerSaysTooMuch;

        const count = try posix.read(pipe, self.room[self.length..]);
        if (count == 0) return error.ServerHasEnded;
        self.length += count;
    }

    fn said(self: *const Neighbour, what: net.Said) ?[]const u8 {
        var rest = self.room[0..self.length];
        while (std.mem.indexOfScalar(u8, rest, '\n')) |end_of_line| {
            const line = rest[0..end_of_line];
            if (std.mem.startsWith(u8, line, what.beginning())) return line[what.beginning().len..];
            rest = rest[end_of_line + 1 ..];
        }
        return null;
    }
};
