//! What lies in the folder of a game, and what the engine has to be told about it.
const std = @import("std");
const Disk = @import("disk.zig").Disk;

pub const Game = struct {
    disk: Disk,
    folder: []const u8,
    /// What is made from it.
    made: []const u8,

    pub const Shape = struct { name: []const u8, file: []const u8 };

    /// Other programs show it, so it is what the program is called.
    pub fn name(self: Game) ![]const u8 {
        return std.fs.path.basename(try self.disk.whole(self.folder));
    }

    pub fn hasWorkshop(self: Game) !bool {
        return self.disk.isThere(try self.part("workshop"));
    }

    /// By their names. Their places in this list are what the game and the engine call them.
    pub fn shapes(self: Game) ![]const Shape {
        var all: std.ArrayList(Shape) = .empty;
        for ([_][]const u8{ self.folder, self.made }) |where| {
            for (try self.disk.list(try self.disk.path("{s}/shapes", .{where}), ".kengi")) |file| {
                try all.append(self.disk.arena, .{ .name = std.fs.path.stem(file), .file = try self.disk.path("{s}/shapes/{s}", .{ where, file }) });
            }
        }
        std.mem.sortUnstable(Shape, all.items, {}, comesFirst);

        for (1..@max(all.items.len, 1)) |i| if (std.mem.eql(u8, all.items[i - 1].name, all.items[i].name)) {
            std.debug.print("there are two shapes called {s}: {s} and {s}\n", .{ all.items[i].name, all.items[i - 1].file, all.items[i].file });
            return error.ProgramFailed;
        };
        return all.items;
    }

    fn comesFirst(_: void, a: Shape, b: Shape) bool {
        return std.mem.lessThan(u8, a.name, b.name);
    }

    /// The files of people, in the order in which the engine reads them.
    pub fn characters(self: Game) ![]const []const u8 {
        const folder = try self.part("characters");
        const names = try self.disk.list(folder, ".vrm");
        const files = try self.disk.arena.alloc([]const u8, names.len);
        for (names, files) |own, *file| file.* = try self.disk.path("{s}/{s}", .{ folder, own });
        return files;
    }

    /// Of those that lie ready in the game's folder, or else of those that its workshop has made.
    pub fn firstMap(self: Game) !?[]const u8 {
        for ([_][]const u8{ try self.part("maps"), try self.disk.path("{s}/maps", .{self.made}) }) |maps| {
            const known = try self.disk.list(maps, ".kengi");
            if (known.len > 0) return try self.disk.path("{s}/{s}", .{ maps, known[0] });
        }
        return null;
    }

    /// Adds the options for all that somebody who plays can see and hear.
    pub fn tell(self: Game, words: *std.ArrayList([]const u8)) !void {
        const arena = self.disk.arena;
        if (try self.firstMap()) |map| try words.appendSlice(arena, &.{ "--map", map });

        var files: std.ArrayList([]const u8) = .empty;
        for (try self.shapes()) |shape| try files.append(arena, shape.file);
        for ([_][]const u8{ "--shapes", "--characters" }, [_][]const []const u8{ files.items, try self.characters() }) |option, list| {
            if (list.len > 0) try words.appendSlice(arena, &.{ option, try std.mem.join(arena, ",", list) });
        }

        inline for (.{ "materials", "fonts", "pictures", "sounds" }) |what| {
            const folder = try self.part(what);
            if (self.disk.isThere(folder)) try words.appendSlice(arena, &.{ "--" ++ what, folder });
        }
        if (self.disk.isThere(try self.part("materials"))) {
            try words.appendSlice(arena, &.{ "--packed", try self.disk.path("{s}/materials", .{self.made}) });
        }
    }

    pub fn part(self: Game, what: []const u8) ![]const u8 {
        return self.disk.path("{s}/{s}", .{ self.folder, what });
    }
};
