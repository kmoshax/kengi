//! `kaf`, the compiler of kaflang.
const std = @import("std");
const Command = @import("command.zig").Command;
const Checks = @import("checks/run.zig").Checks;

const help =
    \\kaf run <file or folder> ...     run it, with what comes after
    \\kaf build <file or folder>       make a fast program of it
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

    const name = if (args.len > 1) std.meta.stringToEnum(Command.Name, args[1]) else null;
    const has_path = args.len > 2;
    const command: Command = .{
        .arena = arena,
        .io = init.io,
        .out = &out.interface,
        .home = try findHome(arena, init.io) orelse {
            std.debug.print("the folder library/ of kaflang is nowhere above {s}\n", .{args[0]});
            return 2;
        },
    };
    if (name) |known| switch (known) {
        .self => return checkLanguage(command, has_path and std.mem.eql(u8, args[2], "--write")),
        .check => if (has_path) return command.check(args[2..]),
        .run => if (has_path) return command.run(args[2], args[3..]),
        .build => if (has_path) return command.build(args[2]),
    };

    std.debug.print(help, .{});
    return 2;
}

/// The nearest folder around this program that has the libraries in it.
fn findHome(arena: std.mem.Allocator, io: std.Io) !?[]const u8 {
    const start: []const u8 = try std.process.executableDirPathAlloc(io, arena);
    var folder: ?[]const u8 = start;
    while (folder) |home| : (folder = std.fs.path.dirname(home)) {
        const core = try std.fs.path.join(arena, &.{ home, "library", "core" });
        std.Io.Dir.cwd().access(io, core, .{}) catch continue;
        return home;
    }
    return null;
}

fn checkLanguage(command: Command, write: bool) !u8 {
    var checks: Checks = .{ .arena = command.arena, .io = command.io, .out = command.out, .command = command, .write = write };
    try checks.run();
    return if (checks.wrong == 0) 0 else 1;
}
