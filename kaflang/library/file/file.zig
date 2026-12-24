//! Files on the disk.
const std = @import("std");
const core = @import("core");
const files = std.Io.Dir.cwd;

fn Result(comptime Good: type) type {
    return core.Result(Good, []const u8);
}

pub fn read(path: []const u8) Result([]const u8) {
    const text = files().readFileAlloc(core.io.*, path, core.memory.*, .unlimited) catch |why| return .{ .bad = sentence("read", path, why) };
    return .{ .good = text };
}

pub fn open(path: []const u8) Result(File) {
    const file = files().openFile(core.io.*, path, .{}) catch |why| return .{ .bad = sentence("open", path, why) };
    return .{ .good = .{ .file = file, .path = path } };
}

pub fn create(path: []const u8) Result(File) {
    const file = files().createFile(core.io.*, path, .{}) catch |why| return .{ .bad = sentence("create", path, why) };
    return .{ .good = .{ .file = file, .path = path } };
}

pub const File = struct {
    file: std.Io.File,
    path: []const u8,

    pub fn read(self: File, into: anytype) Result(i64) {
        const count = self.file.readStreaming(core.io.*, &.{into}) catch |why| switch (why) {
            error.EndOfStream => 0,
            else => return .{ .bad = sentence("read", self.path, why) },
        };
        return .{ .good = @intCast(count) };
    }

    pub fn write(self: File, bytes: core.List(u8)) Result(void) {
        self.file.writeStreamingAll(core.io.*, bytes.items) catch |why| return .{ .bad = sentence("write", self.path, why) };
        return .{ .good = {} };
    }

    pub fn close(self: File) void {
        self.file.close(core.io.*);
    }
};

fn sentence(comptime what: []const u8, path: []const u8, why: anyerror) []const u8 {
    const reason: []const u8 = switch (why) {
        error.FileNotFound => "there is no such file",
        error.AccessDenied, error.PermissionDenied => "that is not allowed",
        error.IsDir => "it is a folder",
        else => @errorName(why),
    };
    return core.join([_][]const u8{ "cannot " ++ what ++ " ", path, ": ", reason });
}
