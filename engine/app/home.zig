//! What stays on this computer for whoever plays a game here: what they have chosen, the matches that they saved, and the number by which
//! servers know them when they come again.
const std = @import("std");
const Settings = @import("bridge").Settings;
const Dir = std.Io.Dir;

const chosen = "settings";

pub const Home = struct {
    io: std.Io,
    folder: []const u8,
    /// Which edition of the settings is in the file.
    kept: u32 = 0,

    /// The folder may not be there yet.
    pub fn open(io: std.Io, folder: []const u8) !Home {
        try Dir.cwd().createDirPath(io, folder);
        return .{ .io = io, .folder = folder };
    }

    /// Nothing when nobody has chosen anything yet.
    pub fn settings(self: Home, arena: std.mem.Allocator) []const u8 {
        return self.read(arena, chosen) orelse "";
    }

    /// Made of chance the first time, so it says nothing about anybody.
    pub fn who(self: Home, arena: std.mem.Allocator) !u64 {
        const name = "who";
        if (self.read(arena, name)) |text| if (std.fmt.parseInt(u64, std.mem.trim(u8, text, " \n"), 16)) |number| return number else |_| {};

        var number: u64 = undefined;
        try self.io.randomSecure(std.mem.asBytes(&number));
        try self.write(name, try std.fmt.allocPrint(arena, "{x:0>16}\n", .{number}));
        return number;
    }

    pub fn fileOf(self: Home, arena: std.mem.Allocator, saved: []const u8) ![]const u8 {
        return std.fmt.allocPrint(arena, "{s}/saved/{s}.kengi", .{ self.folder, saved });
    }

    /// Writes down what the game has changed since the last time.
    pub fn keep(self: *Home, now: *const Settings) !void {
        if (now.edition == self.kept) return;
        self.kept = now.edition;
        try self.write(chosen, now.whole());
    }

    fn read(self: Home, arena: std.mem.Allocator, name: []const u8) ?[]const u8 {
        const path = std.fmt.allocPrint(arena, "{s}/{s}", .{ self.folder, name }) catch return null;
        return Dir.cwd().readFileAlloc(self.io, path, arena, .limited(1 << 20)) catch null;
    }

    /// The old file stays until the new one is whole.
    fn write(self: Home, name: []const u8, text: []const u8) !void {
        var folder = try Dir.cwd().openDir(self.io, self.folder, .{});
        defer folder.close(self.io);
        var room: [64]u8 = undefined;
        const unfinished = try std.fmt.bufPrint(&room, "{s}.new", .{name});
        try folder.writeFile(self.io, .{ .sub_path = unfinished, .data = text });
        try folder.rename(unfinished, folder, name, self.io);
    }
};
