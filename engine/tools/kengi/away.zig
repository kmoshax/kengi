//! A folder with a server and everything that it needs, to be taken to another computer. Nothing has to be installed there.
const std = @import("std");
const Build = @import("build.zig").Build;
const words = @import("words");

/// `options` are written down for whenever it starts. The maps are all those beside the one that it begins with.
pub fn putAway(build: Build, folder: []const u8, options: []const []const u8) !void {
    const disk = build.disk;
    try build.serverInto(folder);

    var others: std.ArrayList([]const u8) = .empty;
    var map = try build.game.firstMap();
    var rest = options;
    while (rest.len > 0) : (rest = rest[1..]) {
        const is_map = std.mem.eql(u8, words.nameIn(rest[0]) orelse "", "map") and rest.len > 1;
        if (!is_map) {
            try others.append(disk.arena, try disk.path(" '{s}'", .{rest[0]}));
            continue;
        }
        map = rest[1];
        rest = rest[1..];
    }

    var of_map: []const u8 = "";
    if (map) |first| {
        const beside = std.fs.path.dirname(first) orelse ".";
        for (try disk.list(beside, ".kengi")) |name| {
            try disk.copy(try disk.path("{s}/{s}", .{ beside, name }), try disk.path("{s}/maps/{s}", .{ folder, name }));
        }
        of_map = try disk.path(" --map 'maps/{s}'", .{std.fs.path.basename(first)});
    }

    const start = try disk.path("{s}/start", .{folder});
    try disk.writeProgram(start, try disk.path(
        \\#!/bin/sh
        \\cd "$(dirname "$0")" && exec bin/kengi-server --game 'bin/{s}'{s} --home .{s} "$@"
        \\
    , .{ try build.game.name(), of_map, try std.mem.concat(disk.arena, u8, others.items) }));
    std.debug.print("the server is in {s}, and {s} runs it\n", .{ folder, start });
}
