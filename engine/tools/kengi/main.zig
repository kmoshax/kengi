//! Builds a game with the engine and runs it. While playing, saved code of the game and saved shaders show up in the running match.
const std = @import("std");
const Build = @import("build.zig").Build;
const Disk = @import("disk.zig").Disk;
const Game = @import("game.zig").Game;
const Programs = @import("programs.zig").Programs;
const tour = @import("tour.zig").tour;
const wishes = @import("wishes.zig");
const Wishes = wishes.Wishes;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const disk: Disk = .{ .io = init.io, .arena = arena };
    const programs: Programs = .{ .io = init.io, .arena = arena };
    programs.endWithUs();

    // The file `engine/kengi` says where the engine is.
    const words = try init.minimal.args.toSlice(arena);
    const own = words[0..2];
    const wanted = Wishes.read(arena, words[2..]) catch {
        std.debug.print("{s}", .{wishes.help});
        return 1;
    };
    for (wanted.games) |game| if ((try disk.list(game, ".kf")).len == 0) {
        std.debug.print("there is no game in \"{s}\"\n", .{game});
        return 1;
    };

    if (wanted.mode == .tour) return tour(disk, programs, own, wanted);
    if (wanted.games.len > 1) return checkAll(programs, own, wanted);

    const game: Game = .{ .disk = disk, .folder = wanted.games[0], .made = try disk.path("{s}/.made", .{wanted.games[0]}) };
    const build: Build = .{
        .disk = disk,
        .programs = programs,
        .engine = own[1],
        .game = game,
        .speed = if (wanted.has(.release)) .release else if (wanted.mode != .check or wanted.has(.live)) .live else .check,
    };
    if (wanted.mode == .run) {
        const tool = build.makeTool(wanted.options[0]) catch |why| return if (why == error.ProgramFailed) 1 else why;
        return programs.need(try std.mem.concat(arena, []const u8, &.{ &.{tool}, wanted.options[1..] }));
    }
    if (!wanted.has(.built)) build.all() catch |why| return if (why == error.ProgramFailed) 1 else why;
    if (wanted.mode == .build) return 0;

    if (build.speed == .live) try build.watch();
    defer programs.endAll();
    return programs.need(try matchOf(init, build, wanted));
}

/// The engine, and all that it has to know.
fn matchOf(init: std.process.Init, build: Build, wanted: Wishes) ![]const []const u8 {
    const disk = build.disk;
    var words: std.ArrayList([]const u8) = .empty;
    try words.appendSlice(disk.arena, &.{
        try disk.path("{s}/bin/kengi", .{try build.engineFolder()}), @tagName(wanted.mode),
        "--game",                                                    try build.program(),
        "--shaders",                                                 try disk.path("{s}/shaders", .{build.game.made}),
        "--kept",                                                    try disk.path("{s}/kengi", .{try cacheOf(init)}),
    });
    try build.game.tell(&words);

    if (wanted.mode == .check) {
        // What is played again may lie among the problems.
        const problems = try disk.path("{s}/{s}", .{ build.game.made, if (wanted.asks("--again")) "again" else "problems" });
        try disk.empty(problems);
        const turns = try disk.path("{s}/kengi-turns", .{init.environ_map.get("TMPDIR") orelse "/tmp"});
        try words.appendSlice(disk.arena, &.{ "--problems", problems, "--turns", turns });
    }
    if (wanted.mode != .check) try words.appendSlice(disk.arena, &.{ "--home", try homeOf(init, try build.game.name()) });
    try words.appendSlice(disk.arena, wanted.options);
    return words.items;
}

/// Where a game keeps what belongs to whoever plays it.
fn homeOf(init: std.process.Init, game: []const u8) ![]const u8 {
    const arena = init.arena.allocator();
    if (init.environ_map.get("XDG_DATA_HOME")) |folder| return std.fmt.allocPrint(arena, "{s}/kengi/{s}", .{ folder, game });
    return std.fmt.allocPrint(arena, "{s}/.local/share/kengi/{s}", .{ init.environ_map.get("HOME") orelse "/tmp", game });
}

/// Where programs keep what they can make again.
fn cacheOf(init: std.process.Init) ![]const u8 {
    if (init.environ_map.get("XDG_CACHE_HOME")) |folder| return folder;
    return std.fmt.allocPrint(init.arena.allocator(), "{s}/.cache", .{init.environ_map.get("HOME") orelse "/tmp"});
}

/// What one says is shown when it is done, so that nothing is mixed.
fn checkAll(programs: Programs, own: []const []const u8, wanted: Wishes) !u8 {
    const Check = struct {
        fn run(with: Programs, words: []const []const u8, game: []const u8, worst: *std.atomic.Value(u8)) std.Io.Cancelable!void {
            const said = with.listen(words, .none) catch |why| std.debug.panic("cannot check {s}: {t}", .{ game, why });
            std.debug.print("== {s}\n{s}\n", .{ game, said.text });
            _ = worst.fetchMax(said.code, .monotonic);
        }
    };

    var worst: std.atomic.Value(u8) = .init(0);
    var all: std.Io.Group = .init;
    for (wanted.games) |game| {
        var words: std.ArrayList([]const u8) = .empty;
        try words.appendSlice(programs.arena, own);
        try words.appendSlice(programs.arena, &.{ "check", game });
        try words.appendSlice(programs.arena, wanted.given);
        try all.concurrent(programs.io, Check.run, .{ programs, words.items, game, &worst });
    }
    try all.await(programs.io);
    return worst.load(.monotonic);
}
