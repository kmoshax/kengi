//! The levels of a game: all map files that lie beside the one it began with, and those in folders that somebody has named.
const std = @import("std");
const File = @import("bridge").File;
const Host = @import("host").Host;
const Map = @import("scene").Map;
const max_levels = @import("bridge").max_levels;
const readMap = @import("scene").readMap;
const Dir = std.Io.Dir;

const ending = ".kengi";

/// Where levels can lie.
pub const Folders = struct {
    /// The file of the one that is played. Nothing when none is.
    played: []const u8,
    /// Further folders, with commas between.
    others: []const u8,

    /// Of two with the same name the one beside the level that is played counts, and then the one in the first folder.
    fn all(self: Folders) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, self.others, ',');
    }
};

/// What is wrong with the file is told with its name.
pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Map {
    return readMap(arena, io, path) catch |reason| {
        std.log.err("cannot use the map {s}: {t}", .{ path, reason });
        return reason;
    };
}

/// Puts a game into a level. No command may be running.
pub fn enter(host: *Host, path: []const u8, world: ?Map) !void {
    host.shared.level = if (path.len > 0) try .of(path) else .{};
    if (world) |map| try host.shared.pieces.map.take(map);
}

/// Every name once, sorted by it.
pub fn list(arena: std.mem.Allocator, io: std.Io, folders: Folders) ![]const File {
    var found: std.ArrayList(File) = .empty;
    if (folders.played.len > 0) try add(arena, io, folderOf(folders.played), &found);
    var others = folders.all();
    while (others.next()) |folder| try add(arena, io, folder, &found);
    std.mem.sort(File, found.items, {}, comesFirst);
    return found.items;
}

/// After the last one comes the first.
pub fn after(arena: std.mem.Allocator, io: std.Io, folders: Folders) ![]const u8 {
    const all = try list(arena, io, folders);
    for (all, 0..) |*file, number| {
        if (std.mem.eql(u8, file.name(), std.fs.path.stem(folders.played))) return all[(number + 1) % all.len].whole();
    }
    return folders.played;
}

/// Where the level lies that a server or a menu has named.
pub fn named(gpa: std.mem.Allocator, io: std.Io, folders: Folders, name: []const u8) !File {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (try list(arena.allocator(), io, folders)) |file| if (std.mem.eql(u8, file.name(), name)) return file;
    std.log.err("the level {s} is not on this computer", .{name});
    return error.NoSuchLevel;
}

/// Folders inside of it hold something else, such as the things that stand in the levels.
fn add(arena: std.mem.Allocator, io: std.Io, path: []const u8, found: *std.ArrayList(File)) !void {
    var folder = try Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);

    const known = found.items.len;
    var entries = folder.iterate();
    while (try entries.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ending)) continue;
        const file: File = try .of(try std.fmt.allocPrint(arena, "{s}/{s}", .{ path, entry.name }));
        for (found.items[0..known]) |*other| {
            if (std.mem.eql(u8, other.name(), file.name())) break;
        } else try found.append(arena, file);
    }
    if (found.items.len > max_levels) return error.TooManyLevels;
}

fn comesFirst(_: void, a: File, b: File) bool {
    return std.mem.lessThan(u8, a.name(), b.name());
}

fn folderOf(path: []const u8) []const u8 {
    return std.fs.path.dirname(path) orelse ".";
}
