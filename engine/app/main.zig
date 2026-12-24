//! The engine program: reads the options, then plays, serves or checks.
const std = @import("std");
const draw = @import("renderer");
const Model = @import("characters").Model;
const pack = @import("scene");
const vrm = @import("vrm");
const check = @import("check.zig");
const options = @import("options.zig");
const Options = options.Options;
const Match = @import("match.zig").Match;
const play = @import("window.zig").play;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var o = Options.read(args) catch {
        std.debug.print("{s}", .{options.help});
        return 2;
    };
    if (o.map.len > 0) o.world = try pack.readMap(arena, init.io, o.map);
    if (o.mode != .serve) o.models = readCharacters(arena, init.gpa, init.io, o) catch return 2;
    switch (o.mode) {
        .serve => {
            var match: Match = undefined;
            try match.start(init.gpa, init.io, o);
            std.log.info("waiting for players on port {d}", .{o.port});
            match.thread.join();
        },
        .join => try play(init.gpa, init.io, o),
        .play => {
            var match: Match = undefined;
            try match.start(init.gpa, init.io, o);
            defer match.end();
            try play(init.gpa, init.io, o);
        },
        .check => return check.run(init.gpa, init.io, o),
    }
    return 0;
}

fn readCharacters(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, o: Options) ![]const Model {
    const models = try arena.alloc(Model, o.characterCount());
    var files = o.characterFiles();
    for (models) |*model| {
        const path = files.next().?;
        model.* = readCharacter(arena, gpa, io, path) catch |reason| {
            std.log.err("cannot use the character {s}: {t}", .{ path, reason });
            return reason;
        };
    }
    return models;
}

fn readCharacter(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Model {
    const file = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited);
    defer gpa.free(file);
    return .init(arena, try vrm.read(arena, gpa, io, file));
}
