//! What somebody who sees a match can ask for on the command line.
const std = @import("std");
const scene = @import("scene");
const File = @import("bridge").File;
const levels = @import("levels");
const Cut = @import("map_cutting").Cut;
const Model = @import("people").Model;
const Album = @import("album.zig").Album;
const Home = @import("home.zig").Home;
const Lettering = @import("lettering.zig").Lettering;

pub const help =
    \\  --game <file>  --shaders <folder>  what to run
    \\  --map <file>                       a .kengi map to play in
    \\  --levels <folders>                 more folders with maps, with commas between
    \\  --characters <files>               .vrm files with commas between
    \\  --shapes <files>                   .kengi files of things that the game can draw, with commas between
    \\  --materials <folder>               scanned materials, and --packed <folder> for what is made of them
    \\  --kept <folder>                    where what takes long to make is kept for the next time, for all games
    \\  --fonts <folder>                   .ttf files
    \\  --pictures <folder>                .png files, also in folders inside of it
    \\  --sounds <folder>                  recordings for the sounds of the game
    \\  --home <folder>                    where the game keeps what somebody has chosen
    \\  --gpu <name>   --size <w>x<h>      the picture, and --fast to not wait for the screen
    \\  --weaker <times>                   pretend that the GPU needs so many times as long, to see what is drawn then
    \\  --delay <ms>   --loss <percent>    pretend to have a bad connection (delay counts both ways)
    \\
;

pub const Options = struct {
    game: [:0]const u8 = "",
    shaders: []const u8 = "",
    map: []const u8 = "",
    levels: []const u8 = "",
    characters: []const u8 = "",
    shapes: []const u8 = "",
    /// Where the scanned materials are, and where what is made of them is kept.
    materials: []const u8 = "",
    @"packed": []const u8 = "",
    /// The folder for what takes long to make, for all games of this computer.
    kept: []const u8 = "",
    fonts: []const u8 = "",
    pictures: []const u8 = "",
    sounds: []const u8 = "",
    home: []const u8 = "",

    gpu: []const u8 = "",
    size: Size = .{},
    fast: bool = false,
    weaker: f32 = 1,

    delay: f32 = 0,
    loss: f32 = 0,

    content: Content = .{},

    const Size = struct {
        width: u32 = 1920,
        height: u32 = 1080,

        pub fn parse(text: []const u8) !Size {
            const width, const height = std.mem.cutScalar(u8, text, 'x') orelse return error.UnknownOption;
            return .{ .width = try std.fmt.parseInt(u32, width, 10), .height = try std.fmt.parseInt(u32, height, 10) };
        }
    };

    /// What the game is called.
    pub fn title(self: *const Options) [:0]const u8 {
        return self.game[self.game.len - std.fs.path.basename(self.game).len ..];
    }

    /// Where levels can lie.
    pub fn folders(self: *const Options) levels.Folders {
        return .{ .played = self.map, .others = self.levels };
    }

    /// Nothing without a folder.
    pub fn readHome(self: *Options, arena: std.mem.Allocator, io: std.Io) !?Home {
        if (self.home.len == 0) return null;
        const home: Home = try .open(io, self.home);
        self.content.settings = home.settings(arena);
        self.content.who = try home.who(arena);
        return home;
    }

    /// The names in a list with commas between.
    pub fn filesOf(list: []const u8) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, list, ',');
    }

    pub fn countOf(list: []const u8) u32 {
        var files = filesOf(list);
        var count: u32 = 0;
        while (files.next()) |_| count += 1;
        return count;
    }
};

/// What was read from all those files and folders.
pub const Content = struct {
    world: ?scene.Map = null,
    /// All that there are on this computer.
    levels: []const File = &.{},
    /// The same, cut into what the GPU draws. Nothing when nothing is drawn.
    cut: ?Cut = null,
    models: []const Model = &.{},
    shapes: []const scene.Map = &.{},
    /// What all those files name.
    scans: []const scene.Scan = &.{},
    /// What is in these folders, by name.
    lettering: Lettering = .{},
    album: Album = .{},
    /// What somebody has chosen, as it stands in its file.
    settings: []const u8 = "",
    /// Whoever sits here, for servers that they come to again.
    who: u64 = 1,
};
