//! A file that is open. Others may look at whatever is read into meanwhile, so another thread reads into memory of its own.
const std = @import("std");
const core = @import("core");
const failing = @import("failing.zig");
const Bytes = core.List(u8);
const Result = failing.Result;
const sentence = failing.sentence;

pub const File = struct {
    file: std.Io.File,
    path: core.Text,

    pub fn read(self: File, into: anytype) Result(i64) {
        const own = core.space(u8, into.len);
        defer core.giveBack(u8, own);
        const count = core.elsewhere(some, .{ self.file, own }) catch |why| return .{ .bad = sentence("read", self.path, why) };
        @memcpy(into[0..count], own[0..count]);
        return .{ .good = @intCast(count) };
    }

    fn some(file: std.Io.File, into: []u8) !usize {
        return file.readStreaming(core.io.*, &.{into}) catch |why| if (why == error.EndOfStream) 0 else why;
    }

    pub fn readBytes(self: File, at: i64, count: i64) Result(Bytes) {
        if (at < 0 or count < 0) return .{ .bad = sentence("read", self.path, error.EndOfStream) };
        const bytes = core.space(u8, @intCast(count));
        core.elsewhere(all, .{ self.file, bytes, @as(u64, @intCast(at)) }) catch |why| {
            core.giveBack(u8, bytes);
            return .{ .bad = sentence("read", self.path, why) };
        };
        return .{ .good = .{ .items = bytes, .capacity = bytes.len } };
    }

    fn all(file: std.Io.File, into: []u8, at: u64) !void {
        const count = try file.readPositionalAll(core.io.*, into, at);
        if (count < into.len) return error.EndOfStream;
    }

    pub fn write(self: File, bytes: Bytes) Result(void) {
        core.elsewhere(std.Io.File.writeStreamingAll, .{ self.file, core.io.*, bytes.items }) catch |why| return .{ .bad = sentence("write", self.path, why) };
        return .{ .good = {} };
    }

    pub fn sync(self: File) Result(void) {
        core.elsewhere(std.Io.File.sync, .{ self.file, core.io.* }) catch |why| return .{ .bad = sentence("write", self.path, why) };
        return .{ .good = {} };
    }

    pub fn size(self: File) Result(i64) {
        const found = self.file.stat(core.io.*) catch |why| return .{ .bad = sentence("look at", self.path, why) };
        return .{ .good = @intCast(found.size) };
    }

    pub fn close(self: File) void {
        self.file.close(core.io.*);
    }
};
