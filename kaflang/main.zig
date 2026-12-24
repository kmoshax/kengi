//! `kaf`, the compiler of kaflang.
const std = @import("std");
const Source = @import("source.zig").Source;
const Mistakes = @import("source.zig").Mistakes;
const reader = @import("read/reader.zig");

const Checks = @import("checks/run.zig").Checks;

const help =
    \\kaf check <file or folder>...   say what is wrong
    \\kaf self                        check the language itself, from the folder of the project
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var out_buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &out_buffer);
    defer out.interface.flush() catch {};
    if (args.len >= 2 and std.mem.eql(u8, args[1], "self")) {
        var checks: Checks = .{
            .arena = arena,
            .io = init.io,
            .out = &out.interface,
            .write = args.len > 2 and std.mem.eql(u8, args[2], "--write"),
        };
        try checks.run();
        return if (checks.wrong == 0) 0 else 1;
    }
    if (args.len < 3 or !std.mem.eql(u8, args[1], "check")) {
        std.debug.print(help, .{});
        return 2;
    }
    var mistakes: Mistakes = .{ .arena = arena };
    var files: usize = 0;
    for (args[2..]) |path| for (try sources(arena, init.io, path)) |source| {
        files += 1;
        _ = try reader.read(arena, source, &mistakes);
    };
    for (mistakes.list.items) |m| try out.interface.print("{f}", .{m});
    if (mistakes.list.items.len == 0) try out.interface.print("ok: {d} files\n", .{files});
    return if (mistakes.list.items.len == 0) 0 else 1;
}

/// A file, or every `.kf` file of a folder and of those inside it.
fn sources(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![]const *const Source {
    var list: std.ArrayList(*const Source) = .empty;
    if (std.mem.endsWith(u8, path, ".kf")) {
        try list.append(arena, try load(arena, io, path));
        return list.items;
    }
    var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
    defer folder.close(io);
    var walk = try folder.walk(arena);
    while (try walk.next(io)) |entry| if (entry.kind == .file and std.mem.endsWith(u8, entry.basename, ".kf"))
        try list.append(arena, try load(arena, io, try std.fs.path.join(arena, &.{ path, entry.path })));
    std.mem.sort(*const Source, list.items, {}, struct {
        fn before(_: void, a: *const Source, b: *const Source) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.before);
    return list.items;
}
fn load(arena: std.mem.Allocator, io: std.Io, path: []const u8) !*const Source {
    const source = try arena.create(Source);
    source.* = .{ .path = path, .text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) };
    return source;
}
