//! What can be asked for on the command line.
const std = @import("std");
const net = @import("network");
const scene = @import("scene");
const Camera = @import("bridge").Camera;
const Cut = @import("map_cutting").Cut;
const Model = @import("people").Model;
const Film = @import("film.zig").Film;
const Patience = @import("host").Patience;
const Lettering = @import("lettering.zig").Lettering;
const Moment = @import("moment.zig").Moment;
const Home = @import("home.zig").Home;
const Saved = @import("saved.zig").Saved;
const Album = @import("album.zig").Album;
const Input = @import("input").Input;
const Key = @import("input").Key;

pub const help =
    \\kengi play              start a match and join it
    \\kengi serve             run a match without a window
    \\kengi join <address>    join a match on another computer
    \\kengi check             play by itself without a window, then report
    \\
    \\  --game <file>  --shaders <folder>  what to run
    \\  --map <file>                       a .kengi map to play in
    \\  --characters <files>               .vrm files with commas between
    \\  --shapes <files>                   .kengi files of things that the game can draw, with commas between
    \\  --materials <folder>               scanned materials, and --packed <folder> for what is made of them
    \\  --kept <folder>                    where what takes long to make is kept for the next time, for all games
    \\  --fonts <folder>                   .ttf files
    \\  --pictures <folder>                .png files, also in folders inside of it
    \\  --sounds <folder>                  recordings for the sounds of the game
    \\  --port <n>     --bots <n>          the match
    \\  --gpu <name>   --size <w>x<h>      the picture, and --fast to not wait for the screen
    \\  --delay <ms>   --loss <percent>    pretend to have a bad connection (delay counts both ways)
    \\  --home <folder>                    where the game keeps what somebody has chosen, and the matches that they saved
    \\  --save <name>                      the match is saved under this name again and again, and goes on from there the next time
    \\  --clock <seconds>                  start at another time of the game's day
    \\  --seconds <n>  --picture <file>    for check, and --eye <x,y,z,yaw,pitch,view> to look from a fixed place.
    \\                                     The view is 1.2 from top to bottom, and less looks closer. Each further --eye
    \\                                     gets a picture and times of its own after the match, such as a-2.png
    \\  --fly <metres per second>          with --eye, each flies ahead as soon as it is looked from
    \\  --turns <folder>                   for check, measure times while no other check with this folder draws
    \\  --stand <yaw,pitch,key...>         for check, the first player stands still, looks there and presses these keys once a
    \\                                     second, such as two,left_mouse
    \\  --press <second:key,...>           for check, the first player presses these keys at these moments, such as 2:escape,2.5:down
    \\  --through <slot>                   for check, what this player sees. The bots have the last slots, such as 63 and 62
    \\  --beside <slot>                    for check, go along with this player and look at them from outside
    \\  --turning <speed>                  every --eye and whoever stands turns left and right, so many radians a second
    \\  --film <n>x<seconds>               put that many pictures, so far apart, on one sheet
    \\  --opening <file>                   for check, a sheet of what is on the screen from the first moment until the world is there
    \\  --change <seconds>                 for check, the match goes on in the next level after so long
    \\  --blind                            for check, draw nothing: movement, the network and sound need no graphics card
    \\  --profile                          for check, say which functions of the game take its time
    \\  --heard <file>                     a .wav file with what the first player heard, for check
    \\  --problems <folder>                where check puts a picture of everything that looks wrong, and a file of that moment
    \\  --again <file>                     for check, play such a moment again with the code as it is now. A --film shows it
    \\  --pose <name>                      with --eye, line up every character there: stand, back, run, hold, bend, fall,
    \\                                     lie, or an expression. With commas between, each gets a picture of its own
    \\
;

/// Options that are one word and one value, by the name of their field.
const simple = .{ "game", "shaders", "map", "characters", "shapes", "materials", "packed", "kept", "fonts", "pictures", "sounds", "port", "bots", "gpu", "delay", "loss", "seconds", "turning", "clock", "fly", "picture", "heard", "problems", "pose", "turns", "opening", "change", "through", "beside", "again", "home", "save" };

pub const Options = struct {
    mode: Mode,
    address: []const u8 = "127.0.0.1",
    game: [:0]const u8 = "",
    shaders: []const u8 = "",
    /// Without one, a match that is checked takes any that is free.
    port: ?u16 = null,
    bots: u32 = 0,

    map: []const u8 = "",
    world: ?scene.Map = null,
    /// The same, cut into what the GPU draws. Nothing when nothing is drawn.
    cut: ?Cut = null,
    characters: []const u8 = "",
    /// Read from those files, wherever there is a picture to draw.
    models: []const Model = &.{},

    shapes: []const u8 = "",
    /// Read from those files, wherever there is a picture to draw.
    shape_files: []const scene.Map = &.{},
    /// What all those files name.
    scans: []const scene.Scan = &.{},

    /// Where the scanned materials are, and where what is made of them is kept.
    materials: []const u8 = "",
    @"packed": []const u8 = "",
    /// The folder for what takes long to make, for all games of this computer.
    kept: []const u8 = "",
    sounds: []const u8 = "",

    fonts: []const u8 = "",
    pictures: []const u8 = "",
    /// What is in that folder, by name.
    lettering: Lettering = .{},
    album: Album = .{},

    gpu: []const u8 = "",
    width: u32 = 1920,
    height: u32 = 1080,
    fast: bool = false,

    delay: f32 = 0,
    loss: f32 = 0,
    /// How many seconds the match has been going on when it begins, to look at another time of day.
    clock: f32 = 0,

    seconds: f32 = 8,
    turning: f32 = 0,
    picture: []const u8 = "",
    heard: []const u8 = "",
    blind: bool = false,
    profile: bool = false,
    film: ?Film = null,
    problems: []const u8 = "",
    all_eyes: [max_eyes]Camera = undefined,
    eye_count: usize = 0,
    fly: f32 = 0,
    stand: ?Input = null,
    all_presses: [max_presses]Press = undefined,
    press_count: usize = 0,
    through: ?u32 = null,
    beside: ?u32 = null,
    pose: []const u8 = "",
    turns: []const u8 = "",
    opening: []const u8 = "",
    /// 0 is never.
    change: f32 = 0,
    again: []const u8 = "",
    /// Read from that file.
    moment: ?Moment = null,
    home: []const u8 = "",
    /// What somebody has chosen, as it stands in its file there.
    settings: []const u8 = "",
    /// Only a name, until `readHome` has made it a file.
    save: []const u8 = "",
    /// Read from that file, when it was there.
    saved: ?Saved = null,
    /// Whoever sits here, for servers that they come to again.
    who: u64 = 1,

    const max_eyes = 32;
    const max_presses = 64;

    pub const Press = struct {
        second: f32,
        key: Key,

        /// Long enough that no picture and no tick can miss it.
        const length = 0.1;

        pub fn isDown(self: Press, time: f32) bool {
            return time >= self.second and time < self.second + length;
        }
    };

    const Mode = enum { play, serve, join, check };

    /// What the game is called.
    pub fn title(self: *const Options) [:0]const u8 {
        return self.game[self.game.len - std.fs.path.basename(self.game).len ..];
    }

    pub fn read(arguments: []const [:0]const u8) !Options {
        if (arguments.len < 2) return error.UnknownOption;
        var options: Options = .{ .mode = std.meta.stringToEnum(Mode, arguments[1]) orelse return error.UnknownOption };

        var next: usize = 2;
        while (next < arguments.len) {
            const argument = arguments[next];
            next += 1;
            if (!std.mem.startsWith(u8, argument, "--")) {
                options.address = argument;
                continue;
            }
            if (std.mem.eql(u8, argument, "--blind")) {
                options.blind = true;
                continue;
            }
            if (std.mem.eql(u8, argument, "--profile")) {
                options.profile = true;
                continue;
            }
            if (std.mem.eql(u8, argument, "--fast")) {
                options.fast = true;
                continue;
            }
            if (next == arguments.len) return error.UnknownOption;
            try options.set(argument[2..], arguments[next]);
            next += 1;
        }
        const wants_pictures = options.picture.len > 0 or options.film != null or options.opening.len > 0;
        if (options.blind and wants_pictures) return error.UnknownOption;
        return options;
    }

    fn set(self: *Options, name: []const u8, value: [:0]const u8) !void {
        if (std.mem.eql(u8, name, "size")) return self.setSize(value);
        if (std.mem.eql(u8, name, "eye")) return self.addEye(value);
        if (std.mem.eql(u8, name, "stand")) return self.setStand(value);
        if (std.mem.eql(u8, name, "press")) return self.setPresses(value);
        if (std.mem.eql(u8, name, "film")) {
            self.film = try .parse(value);
            return;
        }

        inline for (simple) |field| {
            if (std.mem.eql(u8, name, field)) {
                const Value = @FieldType(Options, field);
                @field(self, field) = switch (@typeInfo(Value)) {
                    .optional => |maybe| try std.fmt.parseInt(maybe.child, value, 10),
                    .int => try std.fmt.parseInt(Value, value, 10),
                    .float => try std.fmt.parseFloat(Value, value),
                    else => value,
                };
                return;
            }
        }
        return error.UnknownOption;
    }

    /// The match goes on where this one was, over the same kind of connection.
    pub fn readMoment(self: *Options, arena: std.mem.Allocator, io: std.Io) !void {
        if (self.again.len == 0) return;
        const moment = Moment.read(arena, io, self.again) catch |reason| {
            const why = switch (reason) {
                error.MadeForAnotherEngine => "it was kept by an engine that wrote moments in another way. The check that made it makes a new one",
                else => @errorName(reason),
            };
            std.log.err("cannot play {s} again: {s}", .{ self.again, why });
            return reason;
        };
        self.moment = moment;
        const about = moment.about;
        self.map = about.level.whole();
        self.delay = about.delay;
        self.loss = 0;
        self.bots = 0;
        const has_camera = self.eye_count > 0 or self.beside != null or self.through != null;
        if (!has_camera and !self.blind) self.beside = about.who & 0xffff;
    }

    /// Nothing without a folder.
    pub fn readHome(self: *Options, arena: std.mem.Allocator, io: std.Io) !?Home {
        if (self.home.len == 0) return null;
        const home: Home = try .open(io, self.home);
        self.settings = home.settings(arena);
        self.who = try home.who(arena);
        if (self.save.len > 0) self.save = try home.fileOf(arena, self.save);
        return home;
    }

    /// The match goes on where it was when it was saved, in the same level.
    pub fn readSaved(self: *Options, arena: std.mem.Allocator, io: std.Io) !void {
        if (self.save.len == 0) return;
        const saved = Saved.read(arena, io, self.save) catch |reason| {
            if (reason == error.FileNotFound) return;
            std.log.err("cannot go on with {s}: {t}", .{ self.save, reason });
            return reason;
        };
        self.saved = saved;
        self.map = saved.about.level.whole();
        self.bots = 0;
    }

    fn setSize(self: *Options, value: []const u8) !void {
        const width, const height = std.mem.cutScalar(u8, value, 'x') orelse return error.UnknownOption;
        self.width = try std.fmt.parseInt(u32, width, 10);
        self.height = try std.fmt.parseInt(u32, height, 10);
    }

    fn addEye(self: *Options, value: []const u8) !void {
        if (self.eye_count == max_eyes) return error.UnknownOption;
        const usual: Camera = .{};
        var numbers: [6]f32 = .{ 0, 0, 0, 0, 0, usual.view };
        var texts = std.mem.splitScalar(u8, value, ',');
        for (&numbers) |*number| number.* = try std.fmt.parseFloat(f32, texts.next() orelse break);
        const x, const y, const z, const yaw, const pitch, const view = numbers;
        if (view <= 0 or view >= std.math.pi) {
            std.log.err("nobody can look with a view of {d}: it is an angle in radians, and 1.2 is a usual one", .{view});
            return error.ImpossibleView;
        }
        self.all_eyes[self.eye_count] = .{ .position = .{ x, y, z }, .yaw = yaw, .pitch = pitch, .view = view };
        self.eye_count += 1;
    }

    fn setStand(self: *Options, value: []const u8) !void {
        var texts = std.mem.splitScalar(u8, value, ',');
        var hands: Input = .{};
        hands.yaw = try std.fmt.parseFloat(f32, texts.first());
        hands.pitch = try std.fmt.parseFloat(f32, texts.next() orelse "0");
        while (texts.next()) |key| hands.keys.add(std.meta.stringToEnum(Key, key) orelse return error.UnknownOption);
        self.stand = hands;
    }

    fn setPresses(self: *Options, value: []const u8) !void {
        var texts = std.mem.splitScalar(u8, value, ',');
        while (texts.next()) |text| {
            if (self.press_count == max_presses) return error.UnknownOption;
            const second, const key = std.mem.cutScalar(u8, text, ':') orelse return error.UnknownOption;
            self.all_presses[self.press_count] = .{
                .second = try std.fmt.parseFloat(f32, second),
                .key = std.meta.stringToEnum(Key, key) orelse return error.UnknownOption,
            };
            self.press_count += 1;
        }
    }

    pub fn presses(self: *const Options) []const Press {
        return self.all_presses[0..self.press_count];
    }

    pub fn patience(self: *const Options) Patience {
        return if (self.mode == .check) .of_checks else .of_players;
    }

    /// How far to the left a head is turned now that swings at an even speed.
    pub fn swing(self: *const Options, time: f32) f32 {
        const there_and_back = 1.6;
        const part = @mod(time, there_and_back) / there_and_back;
        return self.turning * there_and_back * (@abs(part - 0.5) - 0.25);
    }

    pub fn eyes(self: *const Options) []const Camera {
        return self.all_eyes[0..self.eye_count];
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

    /// Tells a game what it can draw.
    pub fn describe(self: Options, pieces: anytype) void {
        pieces.people.model_count = countOf(self.characters);
        pieces.shapes.count = countOf(self.shapes);
    }

    pub fn makeWorse(self: Options, wire: *net.Wire) void {
        wire.delay = self.delay / 2;
        wire.loss = self.loss / 100;
    }
};
