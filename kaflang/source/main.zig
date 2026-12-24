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
        .home = try std.fs.path.resolve(arena, &.{ try std.process.executableDirPathAlloc(init.io, arena), "../.." }),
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

fn checkLanguage(command: Command, write: bool) !u8 {
    var checks: Checks = .{ .arena = command.arena, .io = command.io, .out = command.out, .command = command, .write = write };
    try checks.run();
    return if (checks.wrong == 0) 0 else 1;
}
