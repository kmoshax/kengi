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

/// Whoever reads the file meanwhile, or after this was stopped, finds the old one or the new one, and never half of one.
fn replace(path: []const u8, bytes: []const u8) !void {
    const io = core.io.*;
    const before = here().statFile(io, path, .{}) catch |why| if (why == error.FileNotFound) null else return why;
    if (before) |known_| {
        // Such as what a program prints to, which nobody can put another file in the place of.
        if (known_.kind != .file) return here().writeFile(io, .{ .sub_path = path, .data = bytes });
        try here().access(io, path, .{ .write = true });
    }

    // Behind a link, the file that it shows is another one from now on, and not the link.
    var place: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const real = if (before == null) path else place[0..try here().realPathFile(io, path, &place)];
    if (before == null) if (std.fs.path.dirname(path)) |folder_| try folders.makeAll(folder_);

    const usual: std.Io.File.Permissions = .default_file;
    const permissions = if (before) |known_| known_.permissions else usual;
    var fresh = try here().createFileAtomic(io, real, .{ .permissions = permissions, .replace = true });
    defer fresh.deinit(io);
    try fresh.file.writeStreamingAll(io, bytes);
    try fresh.replace(io);
}

pub fn open(path: Text) Result(File) {
    const file = here().openFile(core.io.*, path.slice(), .{}) catch |why| return .{ .bad = sentence("open", path, why) };
    return .{ .good = .{ .file = file, .path = path.copied() } };
}

pub fn create(path: Text) Result(File) {
    const file = here().createFile(core.io.*, path.slice(), .{ .read = true }) catch |why| return .{ .bad = sentence("create", path, why) };
    return .{ .good = .{ .file = file, .path = path.copied() } };
}

pub fn append(path: Text) Result(File) {
    const file = openLast(path.slice()) catch |why| return .{ .bad = sentence("open", path, why) };
    return .{ .good = .{ .file = file, .path = path.copied() } };
}

fn openLast(path: []const u8) !std.Io.File {
    const io = core.io.*;
    while (true) {
        const file = try here().createFile(io, path, .{ .read = true, .truncate = false, .lock = .exclusive, .lock_nonblocking = true });
        errdefer file.close(io);

        // Whoever had it may have put another one in its place before letting go, and then this one has no name any more.
        const known_ = try file.stat(io);
        const named = here().statFile(io, path, .{}) catch |why| if (why == error.FileNotFound) null else return why;
        if (named != null and named.?.inode == known_.inode) {
            try io.vtable.fileSeekTo(io.userdata, file, known_.size);
            return file;
        }
        file.close(io);
    }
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
    return .{ .good = Text.of(buffer[0..length]) };
}

pub fn name(of: Text) Text {
    return .part(std.fs.path.basename(of.slice()));
}

pub fn folder(of: Text) Text {
    return .part(std.fs.path.dirname(of.slice()) orelse ".");
}
