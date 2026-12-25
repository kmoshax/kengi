//! Writes a program again whenever one of its files is saved.
const std = @import("std");
const memory = @import("memory.zig");
const Command = @import("command.zig").Command;

const pause: std.Io.Duration = .fromMilliseconds(30);

pub const Watching = struct {
    command: Command,
    path: []const u8,
    to: []const u8,

    /// Goes on until somebody stops it.
    pub fn run(self: Watching) !noreturn {
        const io = self.command.io;
        var last = try self.stamp();
        while (true) {
            try io.sleep(pause, .awake);
            // Whoever saves a file may be in the middle of it.
            const now = self.stamp() catch continue;
            if (now == last) continue;
            last = now;
            try self.again();
        }
    }

    /// What it needs is given back afterwards, because this may happen all day.
    fn again(self: Watching) !void {
        var arena: std.heap.ArenaAllocator = .init(memory.allocator);
        defer arena.deinit();
        var command = self.command;
        command.arena = arena.allocator();
        _ = try command.write(self.path, self.to);
        try command.out.flush();
    }

    /// Another one after every change.
    fn stamp(self: Watching) !u64 {
        var arena: std.heap.ArenaAllocator = .init(memory.allocator);
        defer arena.deinit();

        var hasher: std.hash.Wyhash = .init(0);
        try self.add(arena.allocator(), &hasher, self.path);
        for (self.command.libraries) |library| try self.add(arena.allocator(), &hasher, library);
        return hasher.final();
    }

    /// A file, or everything that is in a folder.
    fn add(self: Watching, arena: std.mem.Allocator, hasher: *std.hash.Wyhash, path: []const u8) !void {
        const io = self.command.io;
        if (std.mem.endsWith(u8, path, ".kf")) return addFile(io, hasher, std.Io.Dir.cwd(), path);

        var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer folder.close(io);

        var walker = try folder.walk(arena);
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".kf")) continue;
            try addFile(io, hasher, entry.dir, entry.basename);
        }
    }

    fn addFile(io: std.Io, hasher: *std.hash.Wyhash, folder: std.Io.Dir, name: []const u8) !void {
        const changed = (try folder.statFile(io, name, .{})).mtime.nanoseconds;
        hasher.update(name);
        hasher.update(std.mem.asBytes(&changed));
    }
};
