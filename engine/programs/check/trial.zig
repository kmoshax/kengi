//! What a check can be told on the command line, besides what a server and a player can be told.
const std = @import("std");
const Camera = @import("bridge").Camera;
const Film = @import("film.zig").Film;
const Input = @import("input").Input;
const Key = @import("input").Key;

pub const help =
    \\kengi-check              plays by itself without a window, then reports what is wrong
    \\
    \\  --seconds <n>  --picture <file>
    \\  --eye <x,y,z,yaw,pitch,view>       look from a fixed place. The view is 1.2 from top to bottom, and less looks closer. Each further
    \\                                     --eye gets a picture and times of its own after the match, such as a-2.png
    \\  --fly <metres per second>          with --eye, each flies ahead as soon as it is looked from
    \\  --turns <folder>                   measure times while no other check with this folder draws
    \\  --stand <yaw,pitch,key...>         the first player stands still, looks there and presses these keys once a second, such as
    \\                                     two,left_mouse
    \\  --press <second:key,...>           the first player presses these keys at these moments, such as 2:escape,2.5:down
    \\  --through <slot>                   what this player sees. The bots have the last slots, such as 63 and 62
    \\  --beside <slot>                    go along with this player and look at them from outside
    \\  --turning <speed>                  every --eye and whoever stands turns left and right, so many radians a second
    \\  --film <n>x<seconds>               put that many pictures, so far apart, on one sheet
    \\  --opening <file>                   a sheet of what is on the screen from the first moment until the world is there
    \\  --change <seconds>                 the match goes on in the next level after so long
    \\  --blind                            draw nothing: movement, the network and sound need no graphics card
    \\  --profile                          say which functions of the game take its time
    \\  --heard <file>                     a .wav file with what the first player heard
    \\  --problems <folder>                where to put a picture of everything that looks wrong, and a file of that moment
    \\  --again <file>                     play such a moment again with the code as it is now. A --film shows it
    \\  --pose <name>                      with --eye, line up every character there: stand, back, run, hold, bend, fall, lie, or an
    \\                                     expression. With commas between, each gets a picture of its own
    \\  --server <program>                 the server that people play with. Somebody joins it at the end, to see whether it works
    \\
;

pub const Trial = struct {
    seconds: f32 = 8,
    picture: []const u8 = "",
    eye: Eyes = .{},
    fly: f32 = 0,
    turns: []const u8 = "",
    stand: ?Stand = null,
    press: Presses = .{},
    through: ?u32 = null,
    beside: ?u32 = null,
    turning: f32 = 0,
    film: ?Film = null,
    opening: []const u8 = "",
    /// 0 is never.
    change: f32 = 0,
    blind: bool = false,
    profile: bool = false,
    heard: []const u8 = "",
    problems: []const u8 = "",
    again: []const u8 = "",
    pose: []const u8 = "",
    server: []const u8 = "",

    /// How far to the left a head is turned now that swings at an even speed.
    pub fn swing(self: *const Trial, time: f32) f32 {
        const there_and_back = 1.6;
        const part = @mod(time, there_and_back) / there_and_back;
        return self.turning * there_and_back * (@abs(part - 0.5) - 0.25);
    }

    pub fn wantsPictures(self: *const Trial) bool {
        return self.picture.len > 0 or self.film != null or self.opening.len > 0;
    }
};

const Eyes = struct {
    room: [most]Camera = undefined,
    count: usize = 0,

    const most = 32;

    pub fn all(self: *const Eyes) []const Camera {
        return self.room[0..self.count];
    }

    pub fn add(self: *Eyes, text: []const u8) !void {
        if (self.count == most) return error.TooManyEyes;
        const usual: Camera = .{};
        var numbers: [6]f32 = .{ 0, 0, 0, 0, 0, usual.view };
        var texts = std.mem.splitScalar(u8, text, ',');
        for (&numbers) |*number| number.* = try std.fmt.parseFloat(f32, texts.next() orelse break);
        const x, const y, const z, const yaw, const pitch, const view = numbers;
        if (view <= 0 or view >= std.math.pi) {
            std.log.err("nobody can look with a view of {d}: it is an angle in radians, and 1.2 is a usual one", .{view});
            return error.ImpossibleView;
        }
        self.room[self.count] = .{ .position = .{ x, y, z }, .yaw = yaw, .pitch = pitch, .view = view };
        self.count += 1;
    }
};

const Stand = struct {
    hands: Input,

    pub fn parse(text: []const u8) !Stand {
        var texts = std.mem.splitScalar(u8, text, ',');
        var hands: Input = .{};
        hands.yaw = try std.fmt.parseFloat(f32, texts.first());
        hands.pitch = try std.fmt.parseFloat(f32, texts.next() orelse "0");
        while (texts.next()) |key| hands.keys.add(try keyCalled(key));
        return .{ .hands = hands };
    }
};

const Presses = struct {
    room: [most]Press = undefined,
    count: usize = 0,

    const most = 64;

    pub fn all(self: *const Presses) []const Press {
        return self.room[0..self.count];
    }

    pub fn add(self: *Presses, text: []const u8) !void {
        var texts = std.mem.splitScalar(u8, text, ',');
        while (texts.next()) |one| {
            if (self.count == most) return error.TooManyPresses;
            const second, const key = std.mem.cutScalar(u8, one, ':') orelse return error.UnknownOption;
            self.room[self.count] = .{ .second = try std.fmt.parseFloat(f32, second), .key = try keyCalled(key) };
            self.count += 1;
        }
    }
};

const Press = struct {
    second: f32,
    key: Key,

    /// Long enough that no picture and no tick can miss it.
    const length = 0.1;

    pub fn isDown(self: Press, time: f32) bool {
        return time >= self.second and time < self.second + length;
    }
};

fn keyCalled(name: []const u8) !Key {
    return std.meta.stringToEnum(Key, name) orelse error.UnknownKey;
}
