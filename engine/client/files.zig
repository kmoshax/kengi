//! Reads the files that a match is made of, all at the same time, and counts what is done.
const std = @import("std");
const Kept = @import("kept").Kept;
const KeyOf = @import("kept").KeyOf;
const Model = @import("people").Model;
const scene = @import("scene");
const versions = @import("versions");
const vrm = @import("vrm");
const Shown = @import("renderer").Shown;
const levels = @import("levels");
const Options = @import("options.zig").Options;
const cutMap = @import("scans.zig").cutMap;
const scansOfFiles = @import("scans.zig").scansOfFiles;

pub const Files = struct {
    /// Whatever stays as long as the program.
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    options: *Options,
    /// What is only for one level: the one that is played, and the one that comes.
    levels: [2]std.heap.ArenaAllocator,
    level: u1 = 0,
    /// Of `options.content.album`, in the same order. Whoever takes one frees it. None when nothing is drawn.
    pictures: []Waiting = &.{},
    count: u32 = 0,
    done: std.atomic.Value(u32) = .init(0),

    const Waiting = struct {
        shown: Shown = undefined,
        is_there: std.atomic.Value(bool) = .init(false),
        is_taken: bool = false,
    };

    /// Only finds out what there is, which takes a moment. Whoever draws nothing needs no `pictures`.
    pub fn init(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, options: *Options, needs: enum { pictures, no_pictures }) !Files {
        options.content.lettering = try .read(arena, io, options.fonts);
        options.content.album = try .list(arena, io, options.pictures);
        options.content.levels = try levels.list(arena, io, options.folders());
        const pictures = try arena.alloc(Waiting, if (needs == .pictures) options.content.album.files.len else 0);
        for (pictures) |*picture| picture.* = .{};
        return .{
            .arena = arena,
            .gpa = gpa,
            .io = io,
            .options = options,
            .levels = .{ .init(gpa), .init(gpa) },
            .pictures = pictures,
            .count = @intCast(pictures.len + 1 + Options.countOf(options.characters) + Options.countOf(options.shapes)),
        };
    }

    /// How much of it was read, from 0 to 1.
    pub fn share(self: *const Files) f32 {
        return @as(f32, @floatFromInt(self.done.load(.monotonic))) / @as(f32, @floatFromInt(self.count));
    }

    /// The next one that was read, and its number.
    pub fn takePicture(self: *Files) ?struct { usize, Shown } {
        for (self.pictures, 0..) |*picture, number| {
            if (picture.is_taken or !picture.is_there.load(.acquire)) continue;
            picture.is_taken = true;
            return .{ number, picture.shown };
        }
        return null;
    }

    pub fn arePicturesTaken(self: *const Files) bool {
        for (self.pictures) |picture| if (!picture.is_taken) return false;
        return true;
    }

    /// What is wrong with a file is told with its name.
    pub fn read(self: *Files) !void {
        const options = self.options;
        const models = try self.arena.alloc(Model, Options.countOf(options.characters));
        const shapes = try self.arena.alloc(scene.Map, Options.countOf(options.shapes));
        const results = try self.gpa.alloc(anyerror!void, self.count);
        defer self.gpa.free(results);

        var group: std.Io.Group = .init;
        defer group.cancel(self.io);
        var next: usize = 0;
        // Those come first that can be seen first.
        for (0..self.pictures.len) |number| self.begin(&group, results, &next, readPicture, .{ self, number });
        self.begin(&group, results, &next, readWorld, .{self});
        var characters = Options.filesOf(options.characters);
        for (models) |*model| self.begin(&group, results, &next, readCharacter, .{ self, characters.next().?, model });
        var files = Options.filesOf(options.shapes);
        for (shapes) |*shape| self.begin(&group, results, &next, readShape, .{ self, files.next().?, shape });
        try group.await(self.io);
        for (results) |result| try result;

        options.content.models = models;
        options.content.shapes = shapes;
        options.content.scans = try scansOfFiles(self.levels[self.level].allocator(), options.*);
    }

    pub fn free(self: *Files) void {
        while (self.takePicture()) |picture| picture[1].free(self.gpa);
        for (&self.levels) |*level| level.deinit();
    }

    /// Before `readLevel`. What belongs to the level that is still shown stays.
    pub fn expectLevel(self: *Files, path: []const u8) !void {
        self.level ^= 1;
        _ = self.levels[self.level].reset(.free_all);
        self.options.map = try self.levels[self.level].allocator().dupe(u8, path);
        self.options.content.world = null;
        self.options.content.cut = null;
        self.count = 1;
        self.done.store(0, .monotonic);
    }

    pub fn readLevel(self: *Files) !void {
        try self.readWorld();
        self.options.content.scans = try scansOfFiles(self.levels[self.level].allocator(), self.options.*);
        self.done.store(1, .monotonic);
    }

    fn begin(self: *Files, group: *std.Io.Group, results: []anyerror!void, next: *usize, comptime work: anytype, given: anytype) void {
        const Run = struct {
            fn run(files: *Files, about: @TypeOf(given), result: *anyerror!void) void {
                result.* = @call(.auto, work, about);
                _ = files.done.fetchAdd(1, .monotonic);
            }
        };
        group.async(self.io, Run.run, .{ self, given, &results[next.*] });
        next.* += 1;
    }

    fn readPicture(self: *Files, number: usize) anyerror!void {
        const picture = &self.pictures[number];
        picture.shown = try self.options.content.album.read(self.gpa, self.io, number);
        picture.is_there.store(true, .release);
    }

    pub fn readWorld(self: *Files) anyerror!void {
        const path = self.options.map;
        if (path.len == 0) return;
        self.options.content.world = try levels.read(self.levels[self.level].allocator(), self.io, path);
    }

    /// Once everything was read.
    pub fn cutWorld(self: *Files) anyerror!void {
        const options = self.options;
        const map = options.content.world orelse return;
        options.content.cut = try cutMap(self.levels[self.level].allocator(), self.gpa, self.io, options.*, map);
    }

    fn readShape(self: *Files, path: []const u8, shape: *scene.Map) anyerror!void {
        shape.* = scene.readMap(self.arena, self.io, path) catch |reason| return complain("shape", path, reason);
    }

    fn readCharacter(self: *Files, path: []const u8, model: *Model) anyerror!void {
        model.* = self.characterIn(path) catch |reason| return complain("character", path, reason);
    }

    fn characterIn(self: *Files, path: []const u8) !Model {
        const file = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.gpa, .unlimited);
        defer self.gpa.free(file);
        const kept: Kept = .{ .gpa = self.gpa, .io = self.io, .folder = self.options.kept };
        var key: KeyOf(Model) = .of(versions.characters);
        key.add(file);
        if (kept.read(Model, self.arena, key)) |model| return model;

        const model: Model = try .init(self.arena, self.gpa, try vrm.read(self.arena, self.gpa, self.io, file));
        kept.write(Model, key, &model);
        return model;
    }

    fn complain(what: []const u8, path: []const u8, reason: anyerror) anyerror {
        std.log.err("cannot use the {s} {s}: {t}", .{ what, path, reason });
        return reason;
    }
};
