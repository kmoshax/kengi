//! The engine program: reads the options, then plays, serves or checks.
const std = @import("std");
const draw = @import("renderer");
const Model = @import("characters").Model;
const pack = @import("scene");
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
    if (o.characters.len > 0) {
        var list: std.ArrayList(Model) = .empty;
        var names = std.mem.tokenizeScalar(u8, o.characters, ',');
        while (names.next()) |name| try list.append(arena, Model.read(arena, init.io, name) catch |e| {
            std.log.err("cannot use the character {s}: {t}", .{ name, e });
            return 2;
        });
        o.models = list.items;
    }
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
