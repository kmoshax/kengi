//! Files on the disk.
const std = @import("std");
const core = @import("core");
const Text = core.Text;
const Bytes = core.List(u8);
const here = std.Io.Dir.cwd;

pub const File = @import("native/open.zig").File;
const folders = @import("native/folders.zig");
pub const list = folders.list;
pub const listAll = folders.listAll;
pub const makeFolder = folders.make;
pub const makeTemporaryFolder = folders.makeTemporary;
pub const removeFolder = folders.remove;

const failing = @import("native/failing.zig");
const Result = failing.Result;
const sentence = failing.sentence;

pub fn read(path: Text) Result(Text) {
    const text = core.elsewhere(everythingIn, .{path.slice()}) catch |why| return .{ .bad = sentence("read", path, why) };
    return .{ .good = .own(text) };
}

pub fn readBytes(path: Text) Result(Bytes) {
    const bytes = core.elsewhere(everythingIn, .{path.slice()}) catch |why| return .{ .bad = sentence("read", path, why) };
    return .{ .good = .{ .items = bytes, .capacity = bytes.len } };
}

fn everythingIn(path: []const u8) ![]u8 {
    return here().readFileAlloc(core.io.*, path, core.memory.*, .unlimited);
}

pub fn write(bytes: Bytes, to: Text) Result(void) {
    core.elsewhere(replace, .{ to.slice(), bytes.items }) catch |why| return .{ .bad = sentence("write", to, why) };
    return .{ .good = {} };
}

fn replace(path: []const u8, bytes: []const u8) !void {
    const whole_file: std.Io.Dir.WriteFileOptions = .{ .sub_path = path, .data = bytes };
    here().writeFile(core.io.*, whole_file) catch |why| {
        const folder_ = std.fs.path.dirname(path) orelse return why;
        if (why != error.FileNotFound) return why;
        try here().createDirPath(core.io.*, folder_);
        try here().writeFile(core.io.*, whole_file);
    };
}

pub fn open(path: Text) Result(File) {
    const file = here().openFile(core.io.*, path.slice(), .{}) catch |why| return .{ .bad = sentence("open", path, why) };
    return .{ .good = .{ .file = file, .path = path.copied() } };
}

pub fn create(path: Text) Result(File) {
    const file = here().createFile(core.io.*, path.slice(), .{ .read = true }) catch |why| return .{ .bad = sentence("create", path, why) };
    return .{ .good = .{ .file = file, .path = path.copied() } };
}

pub fn isThere(path: Text) bool {
    return known(path) != null;
}

pub fn isFolder(path: Text) bool {
    const file = known(path) orelse return false;
    return file.kind == .directory;
}

pub fn changedAt(path: Text) ?i64 {
    const file = known(path) orelse return null;
    return @intCast(file.mtime.nanoseconds);
}

fn known(path: Text) ?std.Io.File.Stat {
    return here().statFile(core.io.*, path.slice(), .{}) catch null;
}

pub fn move(from: Text, to: Text) Result(void) {
    here().rename(from.slice(), here(), to.slice(), core.io.*) catch |why| return .{ .bad = sentence("move", from, why) };
    return .{ .good = {} };
}

pub fn remove(path: Text) Result(void) {
    here().deleteFile(core.io.*, path.slice()) catch |why| return .{ .bad = sentence("remove", path, why) };
    return .{ .good = {} };
}

pub fn whole(path: Text) Result(Text) {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const length = here().realPathFile(core.io.*, path.slice(), &buffer) catch |why| return .{ .bad = sentence("find", path, why) };
    return .{ .good = Text.part(buffer[0..length]).copied() };
}

pub fn name(of: Text) Text {
    return .part(std.fs.path.basename(of.slice()));
}

pub fn folder(of: Text) Text {
    return .part(std.fs.path.dirname(of.slice()) orelse ".");
}
