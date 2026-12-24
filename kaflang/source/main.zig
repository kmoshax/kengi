//! `kaf`, the compiler of kaflang.
const std = @import("std");
const Mistakes = @import("source.zig").Mistakes;
const sources = @import("sources.zig");
const file = @import("read/file.zig");
const Checker = @import("check/checker.zig").Checker;
const Modules = @import("check/modules.zig").Modules;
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
        const folder = try std.process.executableDirPathAlloc(init.io, arena);
        const library = try std.fs.path.join(arena, &.{ folder, "../../library" });
        return checkModules(arena, init.io, &out.interface, library, args[2..]);
    }

    std.debug.print(help, .{});
    return 2;
}

fn checkLanguage(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, write: bool) !u8 {
    var checks: Checks = .{ .arena = arena, .io = io, .out = out, .write = write };
    try checks.run();
    return if (checks.wrong == 0) 0 else 1;
}

/// Each file or folder is a module of its own.
fn checkModules(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, library: []const u8, paths: []const [:0]const u8) !u8 {
    var mistakes: Mistakes = .{ .arena = arena };
    for (paths) |path| {
        var modules: Modules = .{ .arena = arena, .io = io, .mistakes = &mistakes, .libraries = &.{library} };
        const core = try modules.load("core", try std.fs.path.join(arena, &.{ library, "core" }));
        const module = try modules.load("main", path);
        if (mistakes.list.items.len > 0) break;

        var checker: Checker = .init(arena, &mistakes, core);
        try checker.check(module);
    }

    for (mistakes.list.items) |mistake| try out.print("{f}", .{mistake});
    if (mistakes.list.items.len > 0) return 1;

    try out.print("ok\n", .{});
    return 0;
}
