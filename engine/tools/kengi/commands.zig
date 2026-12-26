//! What the programs of the engine are told, so that a match is there for somebody.
const std = @import("std");
const words = @import("words");
const Plan = @import("plan").Plan;
const Build = @import("build.zig").Build;
const Wishes = @import("wishes.zig").Wishes;

/// Options of the server that whoever plays has to know too.
const known_to_both = [_][]const u8{ "map", "levels", "home", "delay", "loss" };
/// Whoever says one of these wants that match, and no menu.
const names_a_match = [_][]const u8{ "--map", "--save", "--port" };

const Words = std.ArrayList([]const u8);

pub const Commands = struct {
    build: Build,
    wanted: Wishes,
    environment: *const std.process.Environ.Map,

    pub fn all(self: Commands) ![]const []const u8 {
        var command: Words = .empty;
        const options = self.wanted.options;
        switch (self.wanted.mode) {
            .serve => {
                try self.add(&command, &.{try self.engine("kengi-server")});
                try self.addServer(&command);
                try self.add(&command, options);
            },
            .join => {
                const has_address = options.len > 0 and words.nameIn(options[0]) == null;
                try self.add(&command, &.{ try self.engine("kengi"), if (has_address) options[0] else "127.0.0.1" });
                try self.addPlayer(&command);
                try self.add(&command, if (has_address) options[1..] else options);
                try self.addNeighbour(&command);
            },
            .play => {
                const sides = try self.divide(options);
                try self.add(&command, &.{try self.engine("kengi")});
                try self.addPlayer(&command);
                try self.add(&command, sides.player);
                if (!self.namesMatch()) try self.add(&command, &.{"--title"});
                try self.addNeighbour(&command);
                try self.add(&command, sides.server);
            },
            .check => {
                try self.add(&command, &.{ try self.engine("kengi-check"), "--game", try self.build.program() });
                try self.addContent(&command);
                try self.addCheck(&command);
                try self.add(&command, options);
            },
            .tour, .build, .run => unreachable,
        }
        return command.items;
    }

    fn namesMatch(self: Commands) bool {
        for (names_a_match) |option| if (self.wanted.asks(option)) return true;
        return false;
    }

    /// A server beside the window.
    fn addNeighbour(self: Commands, command: *Words) !void {
        try self.add(command, &.{ "--server", try self.engine("kengi-server"), "--owned" });
        try self.addServer(command);
    }

    fn addServer(self: Commands, command: *Words) !void {
        try self.add(command, &.{ "--game", try self.build.program(), "--home", try self.home() });
        if (try self.build.game.firstMap()) |map| try self.add(command, &.{ "--map", map });
        try self.addLevels(command);
    }

    /// Those of the game, and those that whoever plays has added.
    fn addLevels(self: Commands, command: *Words) !void {
        const disk = self.build.disk;
        var folders: Words = .empty;
        for ([_][]const u8{ try disk.path("{s}/maps", .{self.build.game.made}), try disk.path("{s}/levels", .{try self.home()}) }) |folder| {
            if (disk.isThere(folder)) try self.add(&folders, &.{folder});
        }
        if (folders.items.len > 0) try self.add(command, &.{ "--levels", try std.mem.join(disk.arena, ",", folders.items) });
    }

    fn addPlayer(self: Commands, command: *Words) !void {
        try self.add(command, &.{ "--game", try self.build.program(), "--home", try self.home() });
        try self.addContent(command);
        try self.addLevels(command);
    }

    fn addContent(self: Commands, command: *Words) !void {
        const disk = self.build.disk;
        try self.add(command, &.{
            "--shaders", try disk.path("{s}/shaders", .{self.build.game.made}),
            "--kept",    try disk.path("{s}/kengi", .{try self.cache()}),
        });
        try self.build.game.tell(command);
    }

    fn addCheck(self: Commands, command: *Words) !void {
        const disk = self.build.disk;
        // What is played again may lie among the problems.
        const problems = try disk.path("{s}/{s}", .{ self.build.game.made, if (self.wanted.asks("--again")) "again" else "problems" });
        try disk.empty(problems);
        const turns = try disk.path("{s}/kengi-turns", .{self.environment.get("TMPDIR") orelse "/tmp"});
        try self.add(command, &.{ "--server", try self.engine("kengi-server"), "--problems", problems, "--turns", turns });
    }

    /// Everything that is not for the server is for whoever plays, who also complains about what nobody knows.
    fn divide(self: Commands, options: []const []const u8) !struct { player: []const []const u8, server: []const []const u8 } {
        var player: Words = .empty;
        var server: Words = .empty;
        var rest = options;
        while (rest.len > 0) {
            const name = words.nameIn(rest[0]) orelse "";
            const length = words.lengthOf(Plan, name);
            const option = rest[0..@min(rest.len, 1 + (length orelse 0))];
            if (length != null) try self.add(&server, option);
            if (length == null or isKnownToBoth(name)) try self.add(&player, option);
            rest = rest[option.len..];
        }
        return .{ .player = player.items, .server = server.items };
    }

    fn isKnownToBoth(name: []const u8) bool {
        for (known_to_both) |known| if (std.mem.eql(u8, known, name)) return true;
        return false;
    }

    fn add(self: Commands, command: *Words, more: []const []const u8) !void {
        try command.appendSlice(self.build.disk.arena, more);
    }

    fn engine(self: Commands, program: []const u8) ![]const u8 {
        return self.build.disk.path("{s}/bin/{s}", .{ try self.build.engineFolder(), program });
    }

    /// Where a game keeps what belongs to whoever plays it.
    fn home(self: Commands) ![]const u8 {
        const name = try self.build.game.name();
        if (self.environment.get("XDG_DATA_HOME")) |folder| return self.build.disk.path("{s}/kengi/{s}", .{ folder, name });
        return self.build.disk.path("{s}/.local/share/kengi/{s}", .{ self.environment.get("HOME") orelse "/tmp", name });
    }

    /// Where programs keep what they can make again.
    fn cache(self: Commands) ![]const u8 {
        if (self.environment.get("XDG_CACHE_HOME")) |folder| return folder;
        return self.build.disk.path("{s}/.cache", .{self.environment.get("HOME") orelse "/tmp"});
    }
};
