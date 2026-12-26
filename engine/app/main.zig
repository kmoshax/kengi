//! The engine program: reads the options, then plays, serves or checks.
const std = @import("std");
const net = @import("network");
const check = @import("check.zig");
const help = @import("options.zig").help;
const Files = @import("files.zig").Files;
const Match = @import("match.zig").Match;
const Memory = @import("memory.zig").Memory;
const Options = @import("options.zig").Options;
const play = @import("window.zig").play;

const wrong = 1;
const mistake = 2;

pub fn main(init: std.process.Init) !u8 {
    var memory: Memory = .{};
    const result = try run(init, memory.allocator());
    if (memory.end()) return result;

    std.debug.print("SOMETHING IS WRONG: memory was not given back at the end\n", .{});
    return wrong;
}

fn run(init: std.process.Init, gpa: std.mem.Allocator) !u8 {
    const began = net.realNow(init.io);
    const arena = init.arena.allocator();
    var options = Options.read(try init.minimal.args.toSlice(arena)) catch {
        std.debug.print("{s}", .{help});
        return mistake;
    };
    options.readMoment(arena, init.io) catch return mistake;
    const home = try options.readHome(arena, init.io);
    options.readSaved(arena, init.io) catch return mistake;
    var files: Files = try .init(arena, gpa, init.io, &options);
    defer files.free();

    switch (options.mode) {
        .join => try play(gpa, init.io, &options, &files, null, home, began),
        .play => {
            var match: Match = undefined;
            try play(gpa, init.io, &options, &files, &match, home, began);
        },
        .serve => {
            files.readWorld() catch return mistake;
            var match: Match = undefined;
            try match.start(gpa, .{ .io = init.io }, options);
            defer match.end();
            std.log.info("waiting for players on port {d}", .{match.server.wire.ownPort()});
            match.run();
        },
        .check => return check.run(gpa, init.io, &options, &files, home, began),
    }
    return 0;
}
