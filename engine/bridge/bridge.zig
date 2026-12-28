//! The memory that the engine and the game program share.
const std = @import("std");
const math = @import("math");
const hot = @import("hot");
const gpu = @import("shaders");
const pack = @import("scene");
const physics = @import("physics");
const Sounds = @import("sound").Share;
const Shares = @import("shares").Shares;
const input = @import("input");
pub const rows = @import("rows");
const V3 = math.V3;

pub const create = @import("memory.zig").create;
pub const open = @import("memory.zig").open;
pub const wait = @import("memory.zig").wait;
pub const wake = @import("memory.zig").wake;
pub const Ledger = @import("ledger.zig").Ledger;
pub const Wishes = @import("wishes.zig").Wishes;
pub const Settings = @import("wishes.zig").Settings;
pub const Sayings = @import("wishes.zig").Sayings;
pub const Matches = @import("matches.zig").Matches;
pub const MatchWish = @import("matches.zig").Wish;
pub const max_levels = @import("matches.zig").max_levels;
pub const Samples = @import("samples.zig").Samples;
pub const Change = @import("ledger.zig").Change;
pub const most_changes = @import("ledger.zig").most_changes;

pub const max_players = 64;
pub const max_boxes = 131_072;
pub const max_memory = 1024 * 1024;
/// Things in one picture that move and that nobody walks through.
pub const max_things = 1024;
pub const max_flats = 4096;
/// Font files that one game can use.
pub const max_fonts = 8;
pub const max_pictures = 64;
pub const max_flat_lamps = 8;
pub const max_puffs = 4096;
pub const max_flashes = 16;
/// A scanned material that a game or a map names, and how many each of them can use.
pub const Scan = pack.Scan;
pub const max_scans = 64;

pub const Camera = extern struct {
    position: [3]f32 = .{ 0, 2, 6 },
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// Leaning to the left.
    roll: f32 = 0,
    /// Top to bottom, in radians.
    view: f32 = 1.2,
    /// How far ahead the place is that it goes around when the look turns. With 0 it only turns itself.
    arm: f32 = 0,
};

/// Where a file is that lies beside the game.
pub const File = extern struct {
    /// With zeros after it.
    path: [256]u8 = @splat(0),

    pub fn of(path: []const u8) !File {
        var file: File = .{};
        if (path.len >= file.path.len) return error.NameTooLong;
        @memcpy(file.path[0..path.len], path);
        return file;
    }

    /// Without its folder and its ending.
    pub fn name(self: *const File) []const u8 {
        return std.fs.path.stem(self.whole());
    }

    pub fn whole(self: *const File) []const u8 {
        return std.mem.sliceTo(&self.path, 0);
    }
};

/// Flat things over the picture, in the order in which they are drawn, and the outlines that the game has drawn for them itself.
pub const Overlay = extern struct {
    flat_count: u32,
    shape_count: u32,
    band_count: u32,
    curve_count: u32,
    lamp_count: u32,
    flats: [max_flats]gpu.Flat,
    shapes: [256]gpu.Outline,
    bands: [4096]gpu.Band,
    curves: [16384]gpu.Curve,
    lamps: [max_flat_lamps]gpu.FlatLamp,

    pub fn clear(self: *Overlay) void {
        self.flat_count = 0;
        self.shape_count = 0;
        self.band_count = 0;
        self.curve_count = 0;
        self.lamp_count = 0;
    }
};

/// What there are only so many places for in one picture.
pub const Crowd = enum { boxes, people, shapes, puffs, flashes, flats, outlines, lights };

pub const Command = enum(u32) {
    /// Start a fresh world.
    start,
    /// One step for every entity, using `inputs`.
    tick,
    /// One step for the entity in `me` only. Used to predict our own player.
    predict,
    /// Fill `camera` and `boxes` for the player in `me`.
    view,
    /// Our own player goes back to what is known of it at `tick`.
    load,
    /// Everything since then has been predicted again, so now it is known how wrong our own player was.
    correct,
    /// Give a joining player the place in `me`, or free it.
    join,
    leave,
};

/// One number of the world that the game has written down, so that a new build of the game can go on with the world of an older one.
pub const Field = extern struct {
    entity: [32]u8,
    name: [32]u8,
    type: [64]u8,
    /// Where it is in the world of the first entity, then so many numbers further for the next one.
    first: u32,
    stride: u32,
    count: u32,
};

const names_with_walls = found: {
    var found: []const []const u8 = &.{};
    for (std.meta.fieldNames(Shares)) |name| {
        if (@hasDecl(@FieldType(Shares, name), "walls")) found = found ++ .{name};
    }
    break :found found;
};

const Walls = @Tuple(types: {
    var types: []const type = &.{};
    for (names_with_walls) |name| types = types ++ .{@typeInfo(@TypeOf(@FieldType(Shares, name).walls)).@"fn".return_type.?};
    break :types types ++ .{physics.TurnedBoxes};
});

/// What everything is photographed on.
pub const Film = enum(u32) { natural, vivid };

/// What a game says about the weather. Whatever has a share goes from 0 to 1. `shaders.Weather` is what follows from it.
pub const Weather = extern struct {
    rain: f32 = 0,
    snow: f32 = 0,
    sand: f32 = 0,
    /// So many metres around the eye are clear of sand, because there is a roof.
    shelter: f32 = 0,
    /// How wet everything is that has no roof, and how much of it snow covers.
    wet: f32 = 0,
    white: f32 = 0,
    clouds: f32 = 0.35,
    /// In metres for each second.
    wind: [3]f32 = @splat(0),
};

pub const Shared = extern struct {
    /// The engine raises `asked` to run `command`. The game sets `answered` to the same number when it is done.
    asked: u32,
    answered: u32,
    /// So many can play this game. Written when a game program begins.
    seats: u32,
    /// Goes up each time a game program has started and can take commands.
    ready: u32,
    command: Command,
    me: u32,
    /// The player through whose eyes the picture is seen, who is mostly `me`.
    through: u32,
    dt: f32,
    tick: u32,
    /// For a check, which has to go the same way every time. Whatever is worked out in the background is waited for then.
    is_exact: bool,
    /// How far between the last two ticks to draw our own player, from 0 to 1.
    blend: f32,
    /// The tick at which everyone else is drawn, with its fraction.
    showing: f64,
    inputs: [max_players]input.Input,
    /// Those that the game wanted to know about.
    asked_keys: input.Keys,
    mouse: input.Mouse,
    /// What is pressed at this computer, for what lies over the picture.
    hands: input.Input,
    wishes: Wishes,
    sayings: Sayings,
    settings: Settings,
    matches: Matches,
    camera: Camera,
    box_count: u32,
    thing_count: u32,
    things: [max_things]physics.TurnedBox,
    /// Seconds since the match began. Whoever plays is ahead of what they see of others.
    clock: f64,
    clock_ahead: f64,
    /// Where the sun is: its yaw, its height in radians, and dust from 0 to 1. Height 9 means nobody chose.
    sky: [3]f32,
    /// The colour below the horizon, where nothing is built.
    ground: [3]f32,
    film: Film,
    /// The light that looks white on it, in kelvin.
    white: f32,
    /// How much light it takes in, compared with the usual one.
    film_speed: f32,
    weather: Weather,
    /// Seconds since the last picture, and how many pixels this one has.
    picture_dt: f32,
    picture_size: [2]f32,
    overlay: Overlay,
    lens: gpu.Lens,
    /// How much of the match is there, from 0 to 1. Until then nothing of the world can be seen.
    loaded: f32,
    /// The map file. Nothing when there is none.
    level: File,
    /// What the match is about, in a word that the game knows. Only the server has it.
    rules: File,
    /// Different in every match, on the server.
    luck: u32,
    /// The game on the server wants to go on in the next level.
    leaves_level: u32,
    /// The engine fills these before the game starts.
    font_count: u32,
    fonts: [max_fonts]File,
    picture_count: u32,
    pictures: [max_pictures]File,
    puff_count: u32,
    puffs: [max_puffs]gpu.Puff,
    flash_count: u32,
    flashes: [max_flashes]gpu.Lamp,
    /// Written when a game program begins.
    scan_count: u32,
    scans: [max_scans]Scan,
    /// Boxes [0..level_count] never change.
    level_count: u32,
    /// The world of the game, written down after every command that changed it. It is what other computers get, and what is left
    /// when the game crashes.
    kept_count: u32,
    kept: [rows.max_numbers]i64,
    sorts: rows.Sorts,
    /// What the server has told. Only a player's computer has any.
    knowledge: rows.Knowledge,
    /// What the game's libraries remember besides that. It stays on this computer.
    memory_len: u32,
    memory: [max_memory]u8,
    boxes: [max_boxes]gpu.Box,
    /// What the numbers in `kept` mean. Zero fields means there is no world yet.
    field_count: u32,
    fields: [rows.max_columns]Field,
    /// The same for every build with the same fields. Computers with different numbers cannot play together.
    layout: u64,
    /// Entities that did not fit. Anything but zero means a limit in the game is too small.
    dropped: u32,
    /// The same for what the game wanted to draw in this picture.
    left_out: [std.enums.values(Crowd).len]u32,
    /// What the game says about each piece of the world, by its name in the list. Zeros where it says nothing.
    pieces: Shares,
    /// What can be heard.
    sounds: Sounds,
    samples: Samples,
    ledger: Ledger,

    pub fn namedScans(self: *const Shared) []const Scan {
        return self.scans[0..@min(self.scan_count, max_scans)];
    }

    pub fn fontFiles(self: *const Shared) []const File {
        return self.fonts[0..@min(self.font_count, max_fonts)];
    }

    pub fn pictureFiles(self: *const Shared) []const File {
        return self.pictures[0..@min(self.picture_count, max_pictures)];
    }

    /// The next free place of a list, which is then taken. Without one it is remembered that something is missing in the picture.
    pub fn takePlace(self: *Shared, crowd: Crowd, list: anytype, count: *u32) ?*std.meta.Elem(@TypeOf(list)) {
        if (count.* == list.len) {
            self.leaveOut(crowd);
            return null;
        }
        count.* += 1;
        return &list[count.* - 1];
    }

    pub fn leaveOut(self: *Shared, crowd: Crowd) void {
        self.left_out[@backingInt(crowd)] += 1;
    }

    /// Before the game says what is in the next picture.
    pub fn clearPieces(self: *Shared) void {
        inline for (comptime std.meta.fieldNames(Shares)) |name| @field(self.pieces, name).clear();
    }

    /// Whoever looks from elsewhere sees neither what lies over the picture of the player, nor what the game does to it, nor what is only
    /// drawn before their eyes.
    pub fn leaveEye(self: *Shared) void {
        self.overlay.clear();
        self.lens = .{};
        inline for (comptime std.meta.fieldNames(Shares)) |name| {
            if (@hasDecl(@FieldType(Shares, name), "leaveEye")) @field(self.pieces, name).leaveEye();
        }
    }

    pub fn movingThings(self: *const Shared) []const physics.TurnedBox {
        return self.things[0..@min(self.thing_count, max_things)];
    }

    /// Everything that stops movement and rays: what the pieces of the world put into it, and what moves there.
    pub fn walls(self: *Shared) Walls {
        var all: Walls = undefined;
        inline for (names_with_walls, 0..) |name, place| all[place] = @field(self.pieces, name).walls();
        all[names_with_walls.len] = .{ .list = self.movingThings() };
        return all;
    }

    /// The same without what moves.
    pub fn wallsThatStay(self: *Shared) Walls {
        var all = self.walls();
        all[names_with_walls.len] = .{};
        return all;
    }

    /// The distance to the first wall on this way, or `reach`.
    pub const ray = hot.function("Shared.ray", rayNow);

    fn rayNow(self: *Shared, from: V3, direction: V3, reach: f32) f32 {
        return physics.ray(self.walls(), from, direction, reach);
    }

    /// The same without what moves, and what is hit there.
    pub const rayToWhatStays = hot.function("Shared.rayToWhatStays", rayToWhatStaysNow);
    pub const hitWhatStays = hot.function("Shared.hitWhatStays", hitWhatStaysNow);

    fn rayToWhatStaysNow(self: *Shared, from: V3, direction: V3, reach: f32) f32 {
        return physics.ray(self.wallsThatStay(), from, direction, reach);
    }

    fn hitWhatStaysNow(self: *Shared, from: V3, direction: V3, reach: f32) ?physics.Hit {
        return physics.hit(self.wallsThatStay(), from, direction, reach);
    }

    /// Whether something keeps water out of a place that is lower than the water around it.
    pub fn isDry(self: *Shared, place: V3) bool {
        inline for (names_with_walls) |name| {
            const walls_of = @field(self.pieces, name).walls();
            if (@hasDecl(@TypeOf(walls_of), "isDry") and walls_of.isDry(place)) return true;
        }
        return false;
    }

    /// Writes a change into the ledger, where others can follow it.
    pub fn change(self: *Shared, new: Change) void {
        self.ledger.add(new) catch {
            self.dropped += 1;
        };
    }

    /// `painter` is the thing that it belongs to.
    pub fn box(self: *Shared, painter: u32, center: V3, size: V3, turned: math.rotation.Angles, color: V3) void {
        const place = self.takePlace(.boxes, &self.boxes, &self.box_count) orelse return;
        place.* = .{
            .center = center,
            .yaw = turned.yaw,
            .size = size,
            .color = rgb(color),
            .pitch = turned.pitch,
            .roll = turned.roll,
            .painter = painter,
        };
    }
};

/// As 0xBBGGRR.
pub fn rgb(color: V3) u32 {
    const shown = std.math.clamp(color, math.splat(0), math.splat(1)) * math.splat(255);
    const bytes: @Vector(3, u32) = @intFromFloat(shown);
    return bytes[0] | bytes[1] << 8 | bytes[2] << 16;
}
