//! What lies on the disk.
const std = @import("std");
const here = std.Io.Dir.cwd;

pub const Disk = struct {
    io: std.Io,
    /// Everything that is given stays until the end.
    arena: std.mem.Allocator,

    pub fn path(self: Disk, comptime format: []const u8, parts: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.arena, format, parts);
    }

    /// From the beginning of the disk on. It has to be there.
    pub fn whole(self: Disk, of: []const u8) ![]const u8 {
        return here().realPathFileAlloc(self.io, of, self.arena);
    }

    pub fn isThere(self: Disk, file: []const u8) bool {
        here().access(self.io, file, .{}) catch return false;
        return true;
    }

    /// Long ago for one that is not there.
    pub fn changedAt(self: Disk, file: []const u8) i96 {
        const known = here().statFile(self.io, file, .{}) catch return 0;
        return known.mtime.nanoseconds;
    }

    pub fn read(self: Disk, file: []const u8) ![]const u8 {
        return here().readFileAlloc(self.io, file, self.arena, .unlimited);
    }

    pub fn write(self: Disk, file: []const u8, text: []const u8) !void {
        if (std.fs.path.dirname(file)) |folder| try here().createDirPath(self.io, folder);
        try here().writeFile(self.io, .{ .sub_path = file, .data = text });
    }

    pub fn writeProgram(self: Disk, file: []const u8, text: []const u8) !void {
        try here().writeFile(self.io, .{ .sub_path = file, .data = text, .flags = .{ .permissions = .executable_file } });
    }

    pub fn copy(self: Disk, file: []const u8, to: []const u8) !void {
        if (std.fs.path.dirname(to)) |folder| try here().createDirPath(self.io, folder);
        try here().copyFile(file, here(), to, self.io, .{});
    }

    /// The same as `whole`, for a folder that is made when it is not there.
    pub fn wholeOfNew(self: Disk, folder: []const u8) ![]const u8 {
        try here().createDirPath(self.io, folder);
        return self.whole(folder);
    }

    /// Leaves it alone when nothing about it is new, so that nobody takes it for changed.
    pub fn renew(self: Disk, file: []const u8, text: []const u8) !void {
        const before = self.read(file) catch "";
        if (!std.mem.eql(u8, before, text)) try self.write(file, text);
    }

    pub fn remove(self: Disk, what: []const u8) !void {
        try here().deleteTree(self.io, what);
    }

    /// A folder with nothing in it.
    pub fn empty(self: Disk, folder: []const u8) !void {
        try self.remove(folder);
        try here().createDirPath(self.io, folder);
    }

    /// What is in a folder and ends like this, by its name, in order. Nothing when there is no such folder.
    pub fn list(self: Disk, folder: []const u8, ending: []const u8) ![]const []const u8 {
        var found: std.ArrayList([]const u8) = .empty;
        var open = here().openDir(self.io, folder, .{ .iterate = true }) catch return &.{};
        defer open.close(self.io);

        var all = open.iterate();
        while (try all.next(self.io)) |entry| {
            if (std.mem.endsWith(u8, entry.name, ending)) try found.append(self.arena, try self.arena.dupe(u8, entry.name));
        }
        std.mem.sortUnstable([]const u8, found.items, {}, comesFirst);
        return found.items;
    }

    /// The same with all folders inside of it, by their paths from there on. What begins with a dot is left out.
    pub fn listAll(self: Disk, folder: []const u8, ending: []const u8) ![]const []const u8 {
        var found: std.ArrayList([]const u8) = .empty;
        try self.collect(&found, folder, "", ending);
        std.mem.sortUnstable([]const u8, found.items, {}, comesFirst);
        return found.items;
    }

    fn collect(self: Disk, found: *std.ArrayList([]const u8), folder: []const u8, before: []const u8, ending: []const u8) !void {
        for (try self.list(folder, "")) |name| {
            if (name[0] == '.') continue;
            if (std.mem.endsWith(u8, name, ending)) {
                try found.append(self.arena, try self.path("{s}{s}", .{ before, name }));
            } else if (std.fs.path.extension(name).len == 0) {
                try self.collect(found, try self.path("{s}/{s}", .{ folder, name }), try self.path("{s}{s}/", .{ before, name }), ending);
            }
        }
    }

    fn comesFirst(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.lessThan(u8, a, b);
    }
};
