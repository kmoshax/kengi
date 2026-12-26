//! What is in folders, and making and removing them.
const std = @import("std");
const core = @import("core");
const failing = @import("failing.zig");
const Text = core.Text;
const Texts = core.List(Text);
const Result = failing.Result;
const sentence = failing.sentence;
const Dir = std.Io.Dir;
const here = Dir.cwd;

pub fn list(folder: Text) Result(Texts) {
    var found: Found = .{ .goes_deeper = false };
    return found.in(folder);
}

pub fn listAll(folder: Text) Result(Texts) {
    var found: Found = .{ .goes_deeper = true };
    return found.in(folder);
}

const Found = struct {
    paths: Texts = .{},
    goes_deeper: bool,

    /// The folders that somebody is in the middle of. A link may lead back to one of them.
    const Around = struct { inode: std.Io.File.INode, outer: ?*const Around };

    fn in(self: *Found, folder: Text) Result(Texts) {
        const path = std.mem.trimEnd(u8, folder.slice(), "/");
        self.look(if (path.len == 0) folder.slice() else path, null) catch |why| {
            self.paths.drop();
            return .{ .bad = sentence("look into", folder, why) };
        };
        std.mem.sortUnstable(Text, self.paths.items, {}, comesFirst);
        return .{ .good = self.paths };
    }

    fn look(self: *Found, folder: []const u8, outer: ?*const Around) !void {
        var open = try here().openDir(core.io.*, folder, .{ .iterate = true });
        defer open.close(core.io.*);

        const around: Around = .{ .inode = (try open.stat(core.io.*)).inode, .outer = outer };
        var each: ?*const Around = outer;
        while (each) |known| : (each = known.outer) if (known.inode == around.inode) return;

        var entries = open.iterate();
        while (try entries.next(core.io.*)) |entry| {
            var path: Text = if (std.mem.eql(u8, folder, ".")) Text.of(entry.name) else core.join(.{ Text.part(folder), Text.fixed(if (std.mem.endsWith(u8, folder, "/")) "" else "/"), Text.part(entry.name) });
            const is_folder = self.goes_deeper and isFolder(path.slice(), entry.kind);
            if (!is_folder) {
                self.paths.append(path);
                continue;
            }
            defer path.drop();
            try self.look(path.slice(), &around);
        }
    }

    fn isFolder(path: []const u8, kind: std.Io.File.Kind) bool {
        if (kind != .sym_link and kind != .unknown) return kind == .directory;
        const behind = here().statFile(core.io.*, path, .{}) catch return false;
        return behind.kind == .directory;
    }

    fn comesFirst(_: void, one: Text, other: Text) bool {
        return core.before(one, other);
    }
};

pub fn make(path: Text) Result(void) {
    makeAll(path.slice()) catch |why| return .{ .bad = sentence("make", path, why) };
    return .{ .good = {} };
}

/// Also the folders on the way there. The one of Zig never ends where nothing can be made, such as in `/proc`.
pub fn makeAll(path: []const u8) !void {
    makeOne(path) catch |why| {
        const around = std.fs.path.dirname(path) orelse return why;
        if (why != error.FileNotFound) return why;
        try makeAll(around);
        try makeOne(path);
    };
}

fn makeOne(path: []const u8) !void {
    here().createDir(core.io.*, path, .default_dir) catch |why| {
        if (why != error.PathAlreadyExists) return why;
        if ((try here().statFile(core.io.*, path, .{})).kind != .directory) return error.NotDir;
    };
}

pub fn makeTemporary() Result(Text) {
    const outside: Text = .part(core.environ.getPosix("TMPDIR") orelse "/tmp");
    while (true) {
        var number: u32 = undefined;
        core.io.random(std.mem.asBytes(&number));
        var path = core.join(.{ outside, Text.fixed("/kaf-"), number });
        here().createDir(core.io.*, path.slice(), .default_dir) catch |why| {
            defer path.drop();
            if (why == error.PathAlreadyExists) continue;
            return .{ .bad = sentence("make", path, why) };
        };
        return .{ .good = path };
    }
}

pub fn remove(path: Text) Result(void) {
    here().deleteTree(core.io.*, path.slice()) catch |why| return .{ .bad = sentence("remove", path, why) };
    return .{ .good = {} };
}
