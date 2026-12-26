//! `kaf`, the compiler of kaflang.
const std = @import("std");
const memory = @import("memory.zig");
const Command = @import("command.zig").Command;
const Checks = @import("checks/run.zig").Checks;
const Given = @import("given.zig").Given;
const Options = @import("options.zig").Options;
const Watching = @import("watching.zig").Watching;

const help =
    \\kaf run <file or folder> ...     run it, with what comes after
    \\kaf build <file or folder>       make a fast program of it
    \\kaf check <file or folder>...    say what is wrong
    \\kaf format <file or folder>...   write it the way all files of kaflang look
    \\kaf write --to <file.zig> <file or folder>
    \\                                 only the Zig file. With --watch, again after every change
    \\kaf self                         check the language itself, from the folder of kaflang
    \\
    \\--library <folder>, before the path, is where more libraries are
    \\
;

pub fn main(init: std.process.Init) !u8 {
    memory.limitWhatIsStarted();
    var arena_: std.heap.ArenaAllocator = .init(memory.allocator);
    defer arena_.deinit();
    const arena = arena_.allocator();
    const words = try init.minimal.args.toSlice(arena);
    var out_buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &out_buffer);
    defer out.interface.flush() catch {};

    const name = if (words.len > 1) std.meta.stringToEnum(Command.Name, words[1]) else null;
    if (name) |known| {
        const home = try findHome(arena, init.io) orelse {
            std.debug.print("the folder library/ of kaflang is nowhere above {s}\n", .{words[0]});
            return 2;
        };
        const command: Command = .{ .arena = arena, .io = init.io, .out = &out.interface, .home = home };
        return obey(command, known, words[2..]);
    }
    std.debug.print(help, .{});
    return 2;
}

fn obey(from: Command, name: Command.Name, words: []const [:0]const u8) !u8 {
    if (name == .self) {
        const writes = words.len == 1 and std.mem.eql(u8, words[0], "--write");
        if (words.len > 0 and !writes) return unclear("kaf self takes only --write");
        return checkLanguage(from, writes);
    }

    const options = switch (try Options.read(from.arena, name, words)) {
        .good => |options| options,
        .wrong => |why| return unclear(why),
    };
    const given: Given = .{ .arena = from.arena, .io = from.io };
    if (try given.mistakeIn(name, options)) |why| {
        std.debug.print("{s}\n", .{why});
        return 2;
    }

    var command = from;
    command.libraries = options.libraries;

    const path = options.rest[0];
    return switch (name) {
        .self => unreachable,
        .check => try command.check(options.rest),
        .format => try command.format(options.rest),
        .run => try command.run(path, options.rest[1..]),
        .build => try command.build(path),
        .write => {
            const to = options.to.?;
            const status = try command.write(path, to);
            if (!options.watch) return status;
            try command.out.flush();
            try (Watching{ .command = command, .path = path, .to = to }).run();
        },
    };
}

fn unclear(why: []const u8) u8 {
    std.debug.print("{s}. kaf alone says what it can do\n", .{why});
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
