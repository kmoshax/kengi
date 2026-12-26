//! Libraries with a name for every file that lies beside a game, so that a wrong name is found while compiling. What of it is Slang gets
//! the same numbers there.
const std = @import("std");
const Disk = @import("disk.zig").Disk;
const Game = @import("game.zig").Game;

/// `shapes` can only be written when the workshop has made its own.
pub const Library = enum { materials, characters, fonts, pictures, marks, shapes };

pub const Names = struct {
    disk: Disk,
    game: Game,
    /// All code of the game, to see what it imports.
    code: []const []const u8,

    pub fn of(game: Game) !Names {
        const files = try game.disk.listAll(game.folder, ".kf");
        const code = try game.disk.arena.alloc([]const u8, files.len);
        for (files, code) |file, *text| text.* = try game.disk.read(try game.part(file));
        return .{ .disk = game.disk, .game = game, .code = code };
    }

    /// Writes it when the game uses it.
    pub fn write(self: Names, library: Library) !void {
        const name = @tagName(library);
        const folder = try self.disk.path("{s}/library/{s}", .{ self.game.made, name });
        if (!self.isImported(name)) return self.disk.remove(folder);

        if (library != .shapes and !self.disk.isThere(try self.game.part(name))) {
            return self.stop("the {s} of this game are missing: there is no folder {s}/{s}", .{ name, self.game.folder, name });
        }

        var text: std.Io.Writer.Allocating = .init(self.disk.arena);
        const to = &text.writer;
        try to.print("//! Made from the folder `{s}` of the game.\nimport {s}.*\n\n", .{ name, switch (library) {
            .materials, .shapes => "engine",
            .characters => "people",
            .fonts, .pictures => "screen",
            .marks => "marking",
        } });
        switch (library) {
            .materials => try self.describeMaterials(to),
            .characters => for (try self.game.characters(), 0..) |file, number| {
                try self.line(to, std.fs.path.stem(file), "Model(number: {d})", .{number});
            },
            .fonts => for (try self.disk.list(try self.game.part(name), ".ttf")) |file| {
                const font = std.fs.path.stem(file);
                try self.line(to, font, "Font(\"{s}\")", .{font});
            },
            .pictures => try self.describePictures(to),
            .marks => for (try self.marks(), 0..) |file, number| {
                try self.line(to, std.fs.path.stem(file), "Mark(number: {d})", .{number});
            },
            .shapes => for (try self.game.shapes(), 0..) |shape, number| {
                try self.line(to, shape.name, "Shape(number: {d})", .{number});
            },
        }
        try self.disk.renew(try self.disk.path("{s}/{s}.kf", .{ folder, name }), text.written());
    }

    /// A module `own_marks`, with which the engine asks the shaders of the game what a mark looks like.
    pub fn writeSlang(self: Names, folder: []const u8) !void {
        var imports: std.Io.Writer.Allocating = .init(self.disk.arena);
        var cases: std.Io.Writer.Allocating = .init(self.disk.arena);
        for (try self.marks(), 0..) |file, number| {
            const from = try self.disk.whole(try self.disk.path("{s}/marks/{s}", .{ self.game.folder, file }));
            try imports.writer.print("import \"{s}\";\n", .{from});
            try cases.writer.print("    case {d}: return {s}(place);\n", .{ number, try self.nameOf(std.fs.path.stem(file)) });
        }

        try self.disk.renew(try self.disk.path("{s}/own_marks.slang", .{folder}), try self.disk.path(
            \\// Made from the folder `marks` of the game.
            \\__exported import marks.look;
            \\{s}
            \\MarkLook lookOfMark(uint mark, MarkPlace place) {{
            \\    switch (mark) {{
            \\{s}    default: return {{}};
            \\    }}
            \\}}
            \\
        , .{ imports.written(), cases.written() }));
    }

    fn marks(self: Names) ![]const []const u8 {
        return self.disk.list(try self.game.part("marks"), ".slang");
    }

    fn line(self: Names, to: *std.Io.Writer, file: []const u8, comptime meaning: []const u8, parts: anytype) !void {
        try to.print("pub const {s} = " ++ meaning ++ "\n", .{try self.nameOf(file)} ++ parts);
    }

    /// `pistolRound` for `pistol-round`. An underscore stays, because names of scans have it.
    fn nameOf(self: Names, file: []const u8) ![]const u8 {
        var name: std.ArrayList(u8) = .empty;
        var is_next = false;
        for (file) |letter| {
            if (!std.ascii.isAlphanumeric(letter) and letter != '_') {
                is_next = true;
                continue;
            }
            const is_first = name.items.len == 0;
            try name.append(self.disk.arena, if (is_first) std.ascii.toLower(letter) else if (is_next) std.ascii.toUpper(letter) else letter);
            is_next = false;
        }
        return name.items;
    }

    fn isImported(self: Names, library: []const u8) bool {
        for (self.code) |text| {
            var lines = std.mem.splitScalar(u8, text, '\n');
            while (lines.next()) |one| {
                if (!std.mem.startsWith(u8, one, "import ")) continue;
                if (std.mem.eql(u8, std.mem.sliceTo(one["import ".len..], '.'), library)) return true;
            }
        }
        return false;
    }

    /// How wide a scan is stands in its `about.json`.
    fn describeMaterials(self: Names, to: *std.Io.Writer) !void {
        const folder = try self.game.part("materials");
        for (try self.disk.list(folder, "")) |scan| {
            const inside = try self.disk.path("{s}/{s}", .{ folder, scan });
            if (!self.hasPicture(inside, "color")) continue;

            const about = try self.aboutOf(inside);
            const is_sheet = about.over == null and self.hasPicture(inside, "cover");
            const kind = if (is_sheet) "sheet" else "scanned";
            if (about.wide) |wide| {
                try self.line(to, scan, "{s}(\"{s}\", wide: {d}m)", .{ kind, scan, wide });
            } else if (is_sheet) {
                try self.line(to, scan, "{s}(\"{s}\")", .{ kind, scan });
            } else {
                return self.stop("{s}/about.json has to say how many metres the pictures show from left to right: {{ \"wide\": 2 }}", .{inside});
            }
        }
    }

    const About = struct { wide: ?f64 = null, over: ?std.json.Value = null };

    fn aboutOf(self: Names, scan: []const u8) !About {
        const file = try self.disk.path("{s}/about.json", .{scan});
        if (!self.disk.isThere(file)) return .{};
        return std.json.parseFromSliceLeaky(About, self.disk.arena, try self.disk.read(file), .{ .ignore_unknown_fields = true }) catch |why| {
            return self.stop("{s} cannot be read: {t}", .{ file, why });
        };
    }

    fn hasPicture(self: Names, scan: []const u8, what: []const u8) bool {
        for ([_][]const u8{ "jpg", "png" }) |kind| {
            const file = self.disk.path("{s}/{s}.{s}", .{ scan, what, kind }) catch return false;
            if (self.disk.isThere(file)) return true;
        }
        return false;
    }

    /// Those in folders inside of it too. The relief of a picture lies beside it and belongs to it.
    fn describePictures(self: Names, to: *std.Io.Writer) !void {
        const folder = try self.game.part("pictures");
        for (try self.disk.listAll(folder, ".png")) |file| {
            if (std.mem.endsWith(u8, file, "-relief.png")) continue;
            const picture = std.fs.path.stem(file);
            const wide = try self.wideOf(try self.disk.path("{s}/{s}", .{ folder, file }));
            try self.line(to, picture, "Picture(\"{s}\", wide: {d})", .{ picture, wide });
        }
    }

    /// How wide a PNG is when it is 1 high.
    fn wideOf(self: Names, file: []const u8) !f64 {
        const bytes = try self.disk.read(file);
        if (bytes.len < 24) return self.stop("{s} is not a picture", .{file});
        const wide: f64 = @floatFromInt(std.mem.readInt(u32, bytes[16..20], .big));
        const high: f64 = @floatFromInt(std.mem.readInt(u32, bytes[20..24], .big));
        return wide / high;
    }

    fn stop(_: Names, comptime why: []const u8, parts: anytype) error{ProgramFailed} {
        std.debug.print(why ++ "\n", parts);
        return error.ProgramFailed;
    }
};
