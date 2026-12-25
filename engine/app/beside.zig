//! Finds the files of a kind that lie beside a game.
const std = @import("std");
const bridge = @import("bridge");
const File = bridge.File;

/// Also those in folders inside of it, sorted by their paths. None when no folder was given.
pub fn filesIn(arena: std.mem.Allocator, io: std.Io, path: []const u8, ending: []const u8, most: usize) ![]const File {
    var files: std.ArrayList(File) = .empty;
    if (path.len > 0) try add(arena, io, path, ending, &files);
    if (files.items.len > most) {
        std.log.err("{s} has {d} files, and there is room for {d}", .{ path, files.items.len, most });
        return error.TooManyFiles;
    }
    std.mem.sort(File, files.items, {}, comesFirst);
    return files.items;
}

fn add(arena: std.mem.Allocator, io: std.Io, path: []const u8, ending: []const u8, files: *std.ArrayList(File)) !void {
    var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);

    var entries = folder.iterate();
    while (try entries.next(io)) |entry| {
        const inside = try std.fmt.allocPrint(arena, "{s}/{s}", .{ path, entry.name });
        if (std.mem.endsWith(u8, entry.name, ending)) {
            try files.append(arena, try .of(inside));
        } else if (entry.kind != .file) {
            add(arena, io, inside, ending, files) catch |reason| if (reason != error.NotDir) return reason;
        }
    }
}

fn comesFirst(_: void, a: File, b: File) bool {
    return std.mem.lessThan(u8, &a.path, &b.path);
}
