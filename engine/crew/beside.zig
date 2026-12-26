//! Work on another thread, whose result is looked for from picture to picture.
const std = @import("std");

pub fn Beside(comptime Of: type, comptime Result: type, comptime work: fn (*Of) anyerror!Result) type {
    return struct {
        const Self = @This();

        thread: ?std.Thread = null,
        is_done: std.atomic.Value(bool) = .init(false),
        result: anyerror!Result = undefined,

        /// Neither of them may move until the result was taken.
        pub fn start(self: *Self, of: *Of) !void {
            self.is_done.store(false, .release);
            self.thread = try std.Thread.spawn(.{}, run, .{ self, of });
        }

        fn run(self: *Self, of: *Of) void {
            self.result = work(of);
            self.is_done.store(true, .release);
        }

        pub fn isRunning(self: *const Self) bool {
            return self.thread != null;
        }

        /// Only once. Nothing while it is not there.
        pub fn take(self: *Self) !?Result {
            if (self.thread == null or !self.is_done.load(.acquire)) return null;
            return try self.wait();
        }

        /// Whatever it was still doing is finished first. Nothing when it was never started, or its result was taken.
        pub fn wait(self: *Self) !?Result {
            const thread = self.thread orelse return null;
            thread.join();
            self.thread = null;
            return try self.result;
        }
    };
}
