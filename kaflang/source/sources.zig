//! Finds and loads `.kf` files.
const std = @import("std");
const Source = @import("source.zig").Source;

pub const Depth = enum { only_this_folder, folders_inside_too };

/// `path` may also be one file.
pub fn inFolder(arena: std.mem.Allocator, io: std.Io, path: []const u8, depth: Depth) ![]const *const Source {
    var sources: std.ArrayList(*const Source) = .empty;
    if (std.mem.endsWith(u8, path, ".kf")) {
        try sources.append(arena, try load(arena, io, path));
        return sources.items;
    }

    var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);
    switch (depth) {
        .only_this_folder => {
            var each = folder.iterate();
            while (try each.next(io)) |entry| if (isSource(entry.kind, entry.name)) {
                try sources.append(arena, try load(arena, io, try std.fs.path.join(arena, &.{ path, entry.name })));
            };
        },
        .folders_inside_too => {
            var walk = try folder.walk(arena);
            while (try walk.next(io)) |entry| if (isSource(entry.kind, entry.basename)) {
                try sources.append(arena, try load(arena, io, try std.fs.path.join(arena, &.{ path, entry.path })));
            };
        },
    }

    std.mem.sort(*const Source, sources.items, {}, isBefore);
    return sources.items;
}

fn isSource(kind: std.Io.File.Kind, name: []const u8) bool {
    return kind == .file and std.mem.endsWith(u8, name, ".kf");
}

fn isBefore(_: void, one: *const Source, other: *const Source) bool {
    return std.mem.lessThan(u8, one.path, other.path);
}

fn load(arena: std.mem.Allocator, io: std.Io, path: []const u8) !*const Source {
    const source = try arena.create(Source);
    source.* = .{ .path = path, .text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) };
    return source;
}
