//! Every sound of a game, made before it is heard, so that whoever mixes only has to read.
const std = @import("std");
const Recipe = @import("share.zig").Recipe;
const max_sounds = @import("share.zig").max_sounds;
const max_layers = @import("share.zig").max_layers;
const Sound = @import("takes.zig").Sound;
const takes = @import("takes.zig");
const Dir = std.Io.Dir;

pub const Shelf = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the recordings are. Empty when there are none.
    folder: []const u8,
    /// A sound that was made again leaves its old samples here, because somebody may still hear them.
    memory: std.heap.ArenaAllocator,
    sounds: [max_sounds]Sound = @splat(.{}),
    recipes: [max_sounds]Recipe = @splat(.{}),
    /// How many recordings the game asked for that are not there.
    missing: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) Shelf {
        return .{ .gpa = gpa, .io = io, .folder = folder, .memory = .init(gpa) };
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
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();

        var recorded: [max_layers][]const []f32 = @splat(&.{});
        for (recipe.layers[0..recipe.layer_count], recorded[0..recipe.layer_count]) |layer, *list| {
            if (layer.kind == .recording) list.* = try self.readTakes(scratch.allocator(), std.mem.sliceTo(&layer.name, 0), layer.fades);
        }
        return takes.make(self.memory.allocator(), scratch.allocator(), recipe, recorded[0..recipe.layer_count], number);
    }

    /// `name.wav`, or `name-1.wav` and so on when there are several of the same thing.
    fn readTakes(self: *Shelf, gpa: std.mem.Allocator, name: []const u8, fades: f32) ![]const []f32 {
        if (self.folder.len == 0) return &.{};
        var list: std.ArrayList([]f32) = .empty;
        for (0..takes.most + 1) |number| {
            var text: [512]u8 = undefined;
            const path = if (number == 0)
                try std.fmt.bufPrint(&text, "{s}/{s}.wav", .{ self.folder, name })
            else
                try std.fmt.bufPrint(&text, "{s}/{s}-{d}.wav", .{ self.folder, name, number });
            const file = Dir.cwd().readFileAlloc(self.io, path, gpa, .unlimited) catch |reason| switch (reason) {
                error.FileNotFound => continue,
                else => return reason,
            };
            const take = takes.read(gpa, file, fades) catch |reason| {
                std.log.err("cannot use the recording {s}: {t}", .{ path, reason });
                continue;
            };
            try list.append(gpa, take);
        }
        if (list.items.len == 0) {
            self.missing += 1;
            std.log.warn("there is no recording {s}/{s}.wav", .{ self.folder, name });
        }
        return list.items;
    }
};
