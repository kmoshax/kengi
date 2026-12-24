//! `kaf`, the compiler of kaflang.
const std = @import("std");
const Source = @import("source.zig").Source;
const Mistakes = @import("source.zig").Mistakes;
const file = @import("read/file.zig");
const Checks = @import("checks/run.zig").Checks;

const help =
    \\kaf check <file or folder>...   say what is wrong
    \\kaf self                        check the language itself, from the folder of kaflang
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var out_buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);
    defer out.interface.flush() catch {};

    if (args.len >= 2 and std.mem.eql(u8, args[1], "self")) {
        const write = args.len > 2 and std.mem.eql(u8, args[2], "--write");
        return checkLanguage(arena, init.io, &out.interface, write);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "check")) {
        return checkFiles(arena, init.io, &out.interface, args[2..]);
    }

    std.debug.print(help, .{});
    return 2;
}

fn checkLanguage(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, write: bool) !u8 {
    var checks: Checks = .{ .arena = arena, .io = io, .out = out, .write = write };
    try checks.run();
    return if (checks.wrong == 0) 0 else 1;
}

fn checkFiles(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, paths: []const [:0]const u8) !u8 {
    var mistakes: Mistakes = .{ .arena = arena };
    var file_count: usize = 0;
    for (paths) |path| {
        for (try loadAll(arena, io, path)) |source| {
            file_count += 1;
            _ = try file.read(arena, source, &mistakes);
        }
    }

    for (mistakes.list.items) |mistake| try out.print("{f}", .{mistake});
    if (mistakes.list.items.len > 0) return 1;

    try out.print("ok: {d} files\n", .{file_count});
    return 0;
}

/// A file, or every `.kf` file of a folder and of those inside it.
fn loadAll(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const *const Source {
    var sources: std.ArrayList(*const Source) = .empty;
    if (std.mem.endsWith(u8, path, ".kf")) {
        try sources.append(arena, try load(arena, io, path));
        return sources.items;
    }

    var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);
    var walk = try folder.walk(arena);
    while (try walk.next(io)) |entry| {
        const is_source = entry.kind == .file and std.mem.endsWith(u8, entry.basename, ".kf");
        if (is_source) try sources.append(arena, try load(arena, io, try std.fs.path.join(arena, &.{ path, entry.path })));
    }

    std.mem.sort(*const Source, sources.items, {}, isBefore);
    return sources.items;
}

fn isBefore(_: void, one: *const Source, other: *const Source) bool {
    return std.mem.lessThan(u8, one.path, other.path);
}

fn load(arena: std.mem.Allocator, io: std.Io, path: []const u8) !*const Source {
    const source = try arena.create(Source);
    source.* = .{ .path = path, .text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) };
    return source;
}
