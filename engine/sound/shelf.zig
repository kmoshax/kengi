//! Every sound of a game, made before it is heard, so that whoever mixes only has to read.
const std = @import("std");
const Kept = @import("kept").Kept;
const KeyOf = @import("kept").KeyOf;
const Recipe = @import("share.zig").Recipe;
const max_sounds = @import("share.zig").max_sounds;
const max_layers = @import("share.zig").max_layers;
const Sound = @import("takes.zig").Sound;
const takes = @import("takes.zig");
const Dir = std.Io.Dir;

pub const Shelf = struct {
    kept: Kept,
    /// Of the code that makes sounds.
    version: u64,
    /// Where the recordings are. Empty when there are none.
    folder: []const u8,
    /// A sound that was made again leaves its old samples here, because somebody may still hear them.
    memory: std.heap.ArenaAllocator,
    sounds: [max_sounds]Sound = @splat(.{}),
    recipes: [max_sounds]Recipe = @splat(.{}),
    /// How many recordings the game asked for that are not there.
    missing: u32 = 0,

    pub fn init(kept: Kept, version: u64, folder: []const u8) Shelf {
        return .{ .kept = kept, .version = version, .folder = folder, .memory = .init(kept.gpa) };
    }

    pub fn deinit(self: *Shelf) void {
        self.memory.deinit();
    }

    /// Makes what is new or was changed.
    pub fn fill(self: *Shelf, recipes: []const Recipe) !void {
        for (recipes, self.recipes[0..recipes.len], self.sounds[0..recipes.len], 0..) |*recipe, *known, *sound, number| {
            if (std.meta.eql(recipe.*, known.*)) continue;
            known.* = recipe.*;
            sound.* = try self.make(recipe, number);
        }
    }

    pub fn bytes(self: *const Shelf) usize {
        return self.memory.queryCapacity();
    }

    fn make(self: *Shelf, recipe: *const Recipe, number: usize) !Sound {
        var scratch: std.heap.ArenaAllocator = .init(self.kept.gpa);
        defer scratch.deinit();
        const layers = recipe.layers[0..recipe.layer_count];

        var key: KeyOf(Sound) = .of(self.version);
        key.add(recipe.*);
        key.add(number);
        var files: [max_layers][]const File = @splat(&.{});
        for (layers, files[0..layers.len]) |*layer, *list| {
            if (layer.kind == .recording) list.* = try self.readFiles(scratch.allocator(), std.mem.sliceTo(&layer.name, 0));
            key.add(list.len);
            for (list.*) |file| key.add(file.bytes);
        }
        if (self.kept.read(Sound, self.memory.allocator(), key)) |known| return known;

        var recorded: [max_layers][]const []f32 = @splat(&.{});
        var is_whole = true;
        for (layers, files[0..layers.len], recorded[0..layers.len]) |layer, list, *usable| {
            usable.* = try self.takesOf(scratch.allocator(), list, layer.fades);
            if (usable.len < list.len) is_whole = false;
        }
        const sound = try takes.make(self.memory.allocator(), scratch.allocator(), recipe, recorded[0..layers.len], number);
        // A mistake in a recording is told each time.
        if (is_whole) self.kept.write(Sound, key, &sound);
        return sound;
    }

    const File = struct { path: []const u8, bytes: []const u8 };

    /// `name.wav`, or `name-1.wav` and so on when there are several of the same thing.
    fn readFiles(self: *Shelf, scratch: std.mem.Allocator, name: []const u8) ![]const File {
        if (self.folder.len == 0) return &.{};
        var files: std.ArrayList(File) = .empty;
        for (0..takes.most + 1) |number| {
            const path = if (number == 0)
                try std.fmt.allocPrint(scratch, "{s}/{s}.wav", .{ self.folder, name })
            else
                try std.fmt.allocPrint(scratch, "{s}/{s}-{d}.wav", .{ self.folder, name, number });
            const wav = Dir.cwd().readFileAlloc(self.kept.io, path, scratch, .unlimited) catch |reason| switch (reason) {
                error.FileNotFound => continue,
                else => return reason,
            };
            try files.append(scratch, .{ .path = path, .bytes = wav });
        }
        if (files.items.len == 0) {
            self.missing += 1;
            std.log.warn("there is no recording {s}/{s}.wav", .{ self.folder, name });
        }
        return files.items;
    }

    fn takesOf(self: *Shelf, scratch: std.mem.Allocator, files: []const File, fades: f32) ![]const []f32 {
        var list: std.ArrayList([]f32) = .empty;
        for (files) |file| {
            const take = takes.read(scratch, file.bytes, fades) catch |reason| {
                std.log.err("cannot use the recording {s}: {t}", .{ file.path, reason });
                continue;
            };
            try list.append(scratch, take);
        }
        if (files.len > 0 and list.items.len == 0) self.missing += 1;
        return list.items;
    }
};
