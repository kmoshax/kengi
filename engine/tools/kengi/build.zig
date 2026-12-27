//! Makes the engine, the game, and what the workshop of the game makes.
const std = @import("std");
const Disk = @import("disk.zig").Disk;
const Game = @import("game.zig").Game;
const Names = @import("names.zig").Names;
const Mode = @import("wishes.zig").Mode;
const Programs = @import("programs.zig").Programs;

const fastest = [_][]const u8{ "-Dwhole", "-Dengine=fast" };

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
    fn alone(self: Build) !std.Io.File {
        const here = std.Io.Dir.cwd();
        try here.createDirPath(self.disk.io, self.game.made);
        return here.createFile(self.disk.io, try self.disk.path("{s}/building", .{self.game.made}), .{ .lock = .exclusive });
    }

    /// Everything that this mode runs. A server draws nothing.
    pub fn all(self: Build, mode: Mode) !void {
        const io = self.disk.io;
        const lock = try self.alone();
        defer lock.close(io);

        const names: Names = try .of(self.game);
        try names.writeSlang(try self.ownSlang());

        const draws = mode != .serve;
        var engine = try io.concurrent(makeEngine, .{ self, stepsFor(mode) });
        var shaders = try io.concurrent(makeShaders, .{ self, draws });
        var people = try io.concurrent(lookAtPeople, .{ self, draws });
        const game = self.makeGame(names);
        const others = .{ engine.await(io), shaders.await(io), people.await(io) };
        try game;
        inline for (others) |other| try other;
    }

    /// Compilers that go on while somebody plays. Two of them would write into each other's files, so whoever comes second leaves it to the first:
    /// what that one makes reaches both.
    pub fn watch(self: Build, mode: Mode) !void {
        const place = try self.disk.path("{s}/watching", .{self.game.made});
        // The system lets go of it when this program ends.
        _ = std.Io.Dir.cwd().createFile(self.disk.io, place, .{ .lock = .exclusive, .lock_nonblocking = true }) catch |why| switch (why) {
            error.WouldBlock => return,
            else => return why,
        };

        const watching = [_][]const u8{ "--watch", "-fincremental", "--debounce", "5", "--summary", "none" };
        try self.programs.accompany(try self.writeCode(self.game.folder, try self.codeOf("game"), &.{"--watch"}));
        try self.programs.accompany(try self.join(&.{ try self.compileGame(), &watching }));
        if (mode != .serve) try self.programs.accompany(try self.join(&.{ try self.compileShaders(), &watching }));
    }

    /// The names that build.zig has for them.
    fn stepsFor(mode: Mode) []const []const u8 {
        return switch (mode) {
            .serve => &.{"serve"},
            .play, .join => &.{ "play", "serve" },
            .check => &.{ "check", "serve" },
            .tour, .build, .run => &.{ "play", "serve", "check" },
        };
    }

    fn makeEngine(self: Build, steps: []const []const u8) anyerror!void {
        const fast: []const []const u8 = if (self.speed == .release) &fastest else &.{};
        try self.programs.must(try self.join(&.{ try self.zigBuild(steps), &.{ "-p", try self.engineFolder() }, fast }));
    }

    /// The programs of a server, for any Linux on a computer of the last ten years.
    pub fn serverInto(self: Build, folder: []const u8) !void {
        const lock = try self.alone();
        defer lock.close(self.disk.io);
        try self.writeGame(try .of(self.game));

        const anywhere = [_][]const u8{ "-Dtarget=x86_64-linux", "-Dcpu=x86_64_v3" };
        const to = try self.disk.wholeOfNew(folder);
        var engine = try self.disk.io.concurrent(Programs.must, .{ self.programs, try self.join(&.{ try self.zigBuild(&.{"serve"}), &.{ "-p", to }, &fastest, &anywhere }) });
        const game = self.programs.must(try self.join(&.{ try self.compile("game", try self.game.name(), try self.codeOf("game"), to, "fast"), &anywhere }));
        try engine.await(self.disk.io);
        try game;
    }

    fn makeShaders(self: Build, draws: bool) anyerror!void {
        if (draws) try self.programs.must(try self.compileShaders());
    }

    /// A game may bring some of its own, so each has all of them for itself.
    fn compileShaders(self: Build) ![]const []const u8 {
        const own = try self.disk.path("-Down={s}", .{try self.disk.whole(try self.ownSlang())});
        return self.join(&.{ try self.zigBuild(&.{"shaders"}), &.{ own, "-p", self.game.made } });
    }

    fn ownSlang(self: Build) ![]const u8 {
        return self.disk.path("{s}/slang", .{self.game.made});
    }

    fn makeLanguage(self: Build) !void {
        try self.programs.must(&.{ "zig", "build", "--build-file", try self.disk.path("{s}/../kaflang/build.zig", .{self.engine}) });
    }

    fn makeGame(self: Build, names: Names) !void {
        try self.writeGame(names);
        try self.programs.must(try self.compileGame());
    }

    /// Everything but the last step, which makes a program of it.
    fn writeGame(self: Build, names: Names) !void {
        try self.makeLanguage();

        for ([_]@import("names.zig").Library{ .materials, .characters, .fonts, .pictures, .marks }) |library| try names.write(library);
        if (try self.game.hasWorkshop()) try self.work();
        try names.write(.shapes);

        try self.programs.must(try self.writeCode(self.game.folder, try self.codeOf("game"), &.{}));
    }

    /// The workshop is a program too, and may use the folders of the game as libraries. It runs again when it has changed, and what it made before is thrown away.
    fn work(self: Build) !void {
        const made = self.game.made;
        const code = try self.codeOf("workshop");
        try self.programs.must(try self.writeCode(try self.game.part("workshop"), code, &.{ "--library", self.game.folder }));
        try self.programs.must(try self.compile("workshop", "workshop", code, try self.disk.path("{s}/workshop", .{made}), "debug"));

        const maker = try self.disk.path("{s}/workshop/bin/workshop", .{made});
        const mark = try self.disk.path("{s}/workshop/done", .{made});
        if (self.disk.changedAt(mark) > self.disk.changedAt(maker)) return;

        for ([_][]const u8{ "maps", "shapes" }) |kind| try self.disk.empty(try self.disk.path("{s}/{s}", .{ made, kind }));
        if (try self.programs.needIn(&.{try self.disk.whole(maker)}, .{ .path = made }) != 0) return error.ProgramFailed;
        try self.disk.write(mark, "");
    }

    /// A program that the game has for itself in its folder `tools`, such as one that reads the files of another game. It may use the
    /// folders of the game as libraries. Gives where it is then.
    pub fn makeTool(self: Build, name: []const u8) ![]const u8 {
        const folder = try self.game.part(try self.disk.path("tools/{s}", .{name}));
        if ((try self.disk.list(folder, ".kf")).len == 0) {
            std.debug.print("there is no program in \"{s}\"\n", .{folder});
            return error.ProgramFailed;
        }
        const lock = try self.alone();
        defer lock.close(self.disk.io);

        const code = try self.codeOf(try self.disk.path("tool-{s}", .{name}));
        const to = try self.disk.path("{s}/tools/{s}", .{ try self.gameFolder(), name });
        try self.makeLanguage();
        try self.programs.must(try self.writeCode(folder, code, &.{ "--library", self.game.folder }));
        try self.programs.must(try self.compile("workshop", name, code, to, if (self.speed == .release) "fast" else "debug"));
        return self.disk.path("{s}/bin/{s}", .{ to, name });
    }

    /// Only those that are new are looked at, and nobody who wants to play waits for it.
    fn lookAtPeople(self: Build, draws: bool) anyerror!void {
        if (self.speed == .live or !draws) return;
        const rules = try self.disk.path("{s}/tailor/whole/hidden.zig", .{self.engine});
        const mark = try self.disk.path("{s}/seen-people", .{self.game.made});
        const last = self.disk.changedAt(mark);

        var words: std.ArrayList([]const u8) = .empty;
        try words.append(self.disk.arena, try self.disk.path("{s}/zig-out/bin/hidden", .{self.engine}));
        for (try self.game.characters()) |file| {
            if (@max(self.disk.changedAt(file), self.disk.changedAt(rules)) > last) try words.append(self.disk.arena, file);
        }
        if (words.items.len == 1) return;
        try self.programs.must(try self.zigBuild(&.{"hidden"}));
        try self.programs.must(words.items);
        try self.disk.write(mark, "");
    }

    fn codeOf(self: Build, what: []const u8) ![]const u8 {
        return self.disk.path("{s}/{s}.zig", .{ self.game.made, what });
    }

    /// Makes one Zig file of a folder of kaflang.
    fn writeCode(self: Build, folder: []const u8, to: []const u8, more: []const []const u8) ![]const []const u8 {
        var words: std.ArrayList([]const u8) = .empty;
        const kaf = try self.disk.path("{s}/../kaflang/zig-out/bin/kaf", .{self.engine});
        try words.appendSlice(self.disk.arena, &.{ kaf, "write", "--library", try self.disk.path("{s}/library", .{self.engine}) });

        const own = try self.disk.path("{s}/library", .{self.game.made});
        if (self.disk.isThere(own)) try words.appendSlice(self.disk.arena, &.{ "--library", own });
        try words.appendSlice(self.disk.arena, more);
        try words.appendSlice(self.disk.arena, &.{ "--to", to, folder });
        return words.items;
    }

    fn compileGame(self: Build) ![]const []const u8 {
        return self.compile("game", try self.game.name(), try self.codeOf("game"), try self.gameFolder(), switch (self.speed) {
            .live => "debug",
            .check => "safe",
            .release => "fast",
        });
    }

    fn compile(self: Build, step: []const u8, name: []const u8, code: []const u8, to: []const u8, speed: []const u8) ![]const []const u8 {
        const libraries = try self.disk.whole(try self.disk.path("{s}/../kaflang/library", .{self.engine}));
        return self.join(&.{ try self.zigBuild(&.{step}), &.{
            "-p",
            to,
            try self.disk.path("-Dname={s}", .{name}),
            try self.disk.path("-Dcode={s}", .{try self.disk.whole(code)}),
            try self.disk.path("-Dkaflang={s}", .{libraries}),
            try self.disk.path("-Dgame={s}", .{speed}),
        } });
    }

    fn zigBuild(self: Build, steps: []const []const u8) ![]const []const u8 {
        return self.join(&.{ &.{ "zig", "build", "--build-file", try self.disk.path("{s}/build.zig", .{self.engine}) }, steps });
    }

    fn join(self: Build, parts: []const []const []const u8) ![]const []const u8 {
        return std.mem.concat(self.disk.arena, []const u8, parts);
    }
};
