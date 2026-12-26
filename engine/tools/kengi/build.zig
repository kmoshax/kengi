//! Makes the engine, the game, and what the workshop of the game makes.
const std = @import("std");
const Disk = @import("disk.zig").Disk;
const Game = @import("game.zig").Game;
const Names = @import("names.zig").Names;
const Programs = @import("programs.zig").Programs;

pub const Build = struct {
    disk: Disk,
    programs: Programs,
    /// Its folder.
    engine: []const u8,
    game: Game,
    speed: enum { live, check, release },

    pub fn engineFolder(self: Build) ![]const u8 {
        return self.disk.path("{s}/zig-out{s}", .{ self.engine, if (self.speed == .release) "/release" else "" });
    }

    pub fn program(self: Build) ![]const u8 {
        return self.disk.path("{s}/bin/{s}", .{ try self.gameFolder(), try self.game.name() });
    }

    fn gameFolder(self: Build) ![]const u8 {
        return if (self.speed == .release) self.disk.path("{s}/release", .{self.game.made}) else self.game.made;
    }

    /// Several may check the same game at the same time, but only one of them writes its files.
    pub fn all(self: Build) !void {
        const io = self.disk.io;
        const here = std.Io.Dir.cwd();
        try here.createDirPath(io, self.game.made);
        const alone = try here.createFile(io, try self.disk.path("{s}/building", .{self.game.made}), .{ .lock = .exclusive });
        defer alone.close(io);

        const names: Names = try .of(self.game);
        try names.writeSlang(try self.ownSlang());

        var engine = try io.concurrent(makeEngine, .{self});
        var shaders = try io.concurrent(makeShaders, .{self});
        var people = try io.concurrent(lookAtPeople, .{self});
        const game = self.makeGame(names);
        const others = .{ engine.await(io), shaders.await(io), people.await(io) };
        try game;
        inline for (others) |other| try other;
    }

    /// Compilers that go on while somebody plays.
    pub fn watch(self: Build) !void {
        const watching = [_][]const u8{ "--watch", "-fincremental", "--debounce", "5", "--summary", "none" };
        try self.programs.accompany(try self.writeCode(self.game.folder, try self.codeOf("game"), .always));
        try self.programs.accompany(try self.join(&.{ try self.compileGame(), &watching }));
        try self.programs.accompany(try self.join(&.{ try self.compileShaders(), &watching }));
    }

    fn makeEngine(self: Build) anyerror!void {
        const fast: []const []const u8 = if (self.speed == .release) &.{ "-Dwhole", "-Dengine=fast" } else &.{};
        try self.programs.must(try self.join(&.{ try self.zigBuild("engine"), &.{ "-p", try self.engineFolder() }, fast }));
    }

    fn makeShaders(self: Build) anyerror!void {
        try self.programs.must(try self.compileShaders());
    }

    /// A game may bring some of its own, so each has all of them for itself.
    fn compileShaders(self: Build) ![]const []const u8 {
        const own = try self.disk.path("-Down={s}", .{try self.disk.whole(try self.ownSlang())});
        return self.join(&.{ try self.zigBuild("shaders"), &.{ own, "-p", self.game.made } });
    }

    fn ownSlang(self: Build) ![]const u8 {
        return self.disk.path("{s}/slang", .{self.game.made});
    }

    fn makeGame(self: Build, names: Names) !void {
        try self.programs.must(&.{ "zig", "build", "--build-file", try self.disk.path("{s}/../kaflang/build.zig", .{self.engine}) });

        for ([_]@import("names.zig").Library{ .materials, .characters, .fonts, .pictures, .marks }) |library| try names.write(library);
        if (try self.game.hasWorkshop()) try self.work();
        try names.write(.shapes);

        try self.programs.must(try self.writeCode(self.game.folder, try self.codeOf("game"), .once));
        try self.programs.must(try self.compileGame());
    }

    /// The workshop is a program too. It runs again when it has changed, and what it made before is thrown away.
    fn work(self: Build) !void {
        const made = self.game.made;
        const code = try self.codeOf("workshop");
        try self.programs.must(try self.writeCode(try self.game.part("workshop"), code, .once));
        try self.programs.must(try self.compile("workshop", code, try self.disk.path("{s}/workshop", .{made}), "debug"));

        const maker = try self.disk.path("{s}/workshop/bin/workshop", .{made});
        const mark = try self.disk.path("{s}/workshop/done", .{made});
        if (self.disk.changedAt(mark) > self.disk.changedAt(maker)) return;

        for ([_][]const u8{ "maps", "shapes" }) |kind| try self.disk.empty(try self.disk.path("{s}/{s}", .{ made, kind }));
        if (try self.programs.needIn(&.{try self.disk.whole(maker)}, .{ .path = made }) != 0) return error.ProgramFailed;
        try self.disk.write(mark, "");
    }

    /// Takes a few seconds for each of them, so only those that are new are looked at, and nobody who wants to play waits for it.
    fn lookAtPeople(self: Build) anyerror!void {
        if (self.speed == .live) return;
        const tool = try self.disk.path("{s}/vrm/authoring/hidden.ts", .{self.engine});
        const mark = try self.disk.path("{s}/seen-people", .{self.game.made});
        const last = self.disk.changedAt(mark);

        var words: std.ArrayList([]const u8) = .empty;
        try words.appendSlice(self.disk.arena, &.{ "bun", tool });
        for (try self.game.characters()) |file| {
            if (@max(self.disk.changedAt(file), self.disk.changedAt(tool)) > last) try words.append(self.disk.arena, file);
        }
        if (words.items.len == 2) return;
        try self.programs.must(words.items);
        try self.disk.write(mark, "");
    }

    fn codeOf(self: Build, what: []const u8) ![]const u8 {
        return self.disk.path("{s}/{s}.zig", .{ self.game.made, what });
    }

    /// Makes one Zig file of a folder of kaflang, `always` after every change.
    fn writeCode(self: Build, folder: []const u8, to: []const u8, when: enum { once, always }) ![]const []const u8 {
        var words: std.ArrayList([]const u8) = .empty;
        const kaf = try self.disk.path("{s}/../kaflang/zig-out/bin/kaf", .{self.engine});
        try words.appendSlice(self.disk.arena, &.{ kaf, "write", "--library", try self.disk.path("{s}/library", .{self.engine}) });

        const own = try self.disk.path("{s}/library", .{self.game.made});
        if (self.disk.isThere(own)) try words.appendSlice(self.disk.arena, &.{ "--library", own });
        if (when == .always) try words.append(self.disk.arena, "--watch");
        try words.appendSlice(self.disk.arena, &.{ "--to", to, folder });
        return words.items;
    }

    fn compileGame(self: Build) ![]const []const u8 {
        return self.compile(try self.game.name(), try self.codeOf("game"), try self.gameFolder(), switch (self.speed) {
            .live => "debug",
            .check => "safe",
            .release => "fast",
        });
    }

    fn compile(self: Build, name: []const u8, code: []const u8, to: []const u8, speed: []const u8) ![]const []const u8 {
        const libraries = try self.disk.whole(try self.disk.path("{s}/../kaflang/library", .{self.engine}));
        return self.join(&.{ try self.zigBuild("game"), &.{
            "-p",
            to,
            try self.disk.path("-Dname={s}", .{name}),
            try self.disk.path("-Dcode={s}", .{try self.disk.whole(code)}),
            try self.disk.path("-Dkaflang={s}", .{libraries}),
            try self.disk.path("-Dgame={s}", .{speed}),
        } });
    }

    fn zigBuild(self: Build, what: []const u8) ![]const []const u8 {
        return self.join(&.{&.{ "zig", "build", "--build-file", try self.disk.path("{s}/build.zig", .{self.engine}), what }});
    }

    fn join(self: Build, parts: []const []const []const u8) ![]const []const u8 {
        return std.mem.concat(self.disk.arena, []const u8, parts);
    }
};
