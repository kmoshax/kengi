//! The levels of a game: all map files that lie beside the one it began with.
const std = @import("std");
const File = @import("bridge").File;
const Host = @import("host").Host;
const Map = @import("scene").Map;
const readMap = @import("scene").readMap;
const filesIn = @import("files").filesIn;

const most = 256;
const ending = ".kengi";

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

/// After the last one comes the first.
pub fn after(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u8 {
    const all = try beside(arena, io, path);
    for (all, 0..) |*file, number| {
        if (std.mem.eql(u8, file.name(), std.fs.path.stem(path))) return all[(number + 1) % all.len].whole();
    }
    return path;
}

/// Where the level lies that a server has named.
pub fn named(io: std.Io, path: []const u8, name: []const u8) !File {
    var room: [512]u8 = undefined;
    const file = try std.fmt.bufPrint(&room, "{s}/{s}{s}", .{ folderOf(path), name, ending });
    if (std.Io.Dir.cwd().statFile(io, file, .{})) |_| return .of(file) else |_| {}
    std.log.err("the match goes on in the level {s}, which is not on this computer", .{name});
    return error.NoSuchLevel;
}

fn beside(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const File {
    return filesIn(arena, io, folderOf(path), ending, most);
}

fn folderOf(path: []const u8) []const u8 {
    return std.fs.path.dirname(path) orelse ".";
}
