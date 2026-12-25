//! The engine program: reads the options, then plays, serves or checks.
const std = @import("std");
const net = @import("network");
const check = @import("check.zig");
const help = @import("options.zig").help;
const Files = @import("files.zig").Files;
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const play = @import("window.zig").play;

const mistake = 2;

pub fn main(init: std.process.Init) !u8 {
    const began = net.realNow(init.io);
    const arena = init.arena.allocator();
    var options = Options.read(try init.minimal.args.toSlice(arena)) catch {
        std.debug.print("{s}", .{help});
        return mistake;
    };
    var files: Files = try .init(arena, init.gpa, init.io, &options);
    defer files.free();

    switch (options.mode) {
        .join => try play(init.gpa, init.io, &options, &files, null, began),
        .play => {
            var match: Match = undefined;
            try play(init.gpa, init.io, &options, &files, &match, began);
        },
        .serve => {
            files.readWorld() catch return mistake;
            var match: Match = undefined;
            try match.start(init.gpa, .{ .io = init.io }, options);
            defer match.end();
            std.log.info("waiting for players on port {d}", .{options.port});
            match.run();
        },
        .check => return check.run(init.gpa, init.io, &options, &files, began),
    }
    return 0;
}
