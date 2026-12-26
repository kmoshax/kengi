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
const V3 = math.V3;

pub const create = @import("memory.zig").create;
pub const open = @import("memory.zig").open;
pub const wait = @import("memory.zig").wait;
pub const wake = @import("memory.zig").wake;
pub const Ledger = @import("ledger.zig").Ledger;
pub const Change = @import("ledger.zig").Change;

pub const max_players = 64;
pub const max_boxes = 131_072;
pub const max_message = 192 * 1024;
pub const max_solids = 131_072;
/// That a map can have.
pub const max_plants = 16384;
/// Things in one picture that move and that nobody walks through.
pub const max_things = 1024;
pub const max_flats = 4096;
/// Font files that one game can use.
pub const max_fonts = 8;
pub const max_pictures = 64;
pub const max_flat_lamps = 8;
pub const max_puffs = 4096;
pub const max_flashes = 16;
/// So many stay on the walls. A new one takes the place of the oldest.
pub const max_marks = 256;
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
};

/// Something of a map that the game knows by the name of its kind. Its size is compared with a grown one.
pub const Plant = extern struct { position: [3]f32, yaw: f32, size: f32, kind: [12]u8 };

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

pub const Command = enum(u32) {
    /// Start a fresh world.
    start,
    /// One step for every entity, using `inputs`.
    tick,
    /// One step for the entity in `me` only. Used to predict our own player.
    predict,
    /// Fill `camera` and `boxes` for the player in `me`.
    view,
    /// Replace the world with the one in `message`.
    load,
    /// Everything since then has been predicted again, so now it is known how wrong our own player was.
    correct,
    /// Everyone except our own player is drawn moving toward the world in `message`. It does not change the world.
    show,
    /// Give a joining player the place in `me`, or free it.
    join,
    leave,
};

/// One number of the world that the game has written down, so that a new build of the game can go on with the world of an older one.
pub const Field = extern struct {
    entity: [32]u8,
    name: [32]u8,
    type: [64]u8,
    /// From the beginning to this number in the first entity, then `stride` bytes to the next one.
    offset: u32,
    size: u32,
    stride: u32,
    count: u32,
};
pub const max_fields = 512;

const names_with_walls = found: {
    var found: []const []const u8 = &.{};
    for (std.meta.fieldNames(Shares)) |name| {
        if (@hasDecl(@FieldType(Shares, name), "walls")) found = found ++ .{name};
    }
    break :found found;
};

const Walls = @Tuple(types: {
    var types: []const type = &.{ pack.Solids, physics.TurnedBoxes };
    for (names_with_walls) |name| types = types ++ .{@typeInfo(@TypeOf(@FieldType(Shares, name).walls)).@"fn".return_type.?};
    break :types types;
});

/// What everything is photographed on.
pub const Film = enum(u32) { natural, vivid };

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
    /// How far between the last two ticks to draw our own player, from 0 to 1, and everyone else.
    blend: f32,
    blend_others: f32,
    inputs: [max_players]input.Input,
    /// Those that the game wanted to know about.
    asked_keys: input.Keys,
    mouse: input.Mouse,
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
    /// Seconds since the last picture, and how many pixels this one has.
    picture_dt: f32,
    picture_size: [2]f32,
    overlay: Overlay,
    lens: gpu.Lens,
    /// How much of the match is there, from 0 to 1. Until then nothing of the world can be seen.
    loaded: f32,
    /// The map file. Nothing when there is none.
    level: File,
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
    /// How many were left since the match began.
    mark_count: u32,
    marks: [max_marks]gpu.Mark,
    /// Written when a game program begins.
    scan_count: u32,
    scans: [max_scans]Scan,
    /// Boxes [0..level_count] never change.
    level_count: u32,
    /// A world from the server.
    message_len: u32,
    message: [max_message]u8,
    /// The world of the game, written down after every command that changed it. It is what other computers get, and what is left
    /// when the game crashes.
    kept_len: u32,
    kept: [max_message]u8,
    boxes: [max_boxes]gpu.Box,
    /// What the bytes in `kept` mean. Zero fields means there is no world yet.
    field_count: u32,
    fields: [max_fields]Field,
    /// The same for every build with the same fields. Computers with different numbers cannot play together.
    layout: u64,
    /// Entities that did not fit. Anything but zero means a limit in the game is too small.
    dropped: u32,
    /// From the map file. The engine fills these before the game starts.
    solid_count: u32,
    solid_group_count: u32,
    plane_count: u32,
    place_count: u32,
    plant_count: u32,
    solids: [max_solids]pack.Solid,
    solid_groups: [max_solids * 2]pack.solids.Group,
    planes: [max_solids * 8]physics.Plane,
    places: [256]pack.Place,
    water_count: u32,
    waters: [64]pack.Water,
    loose_count: u32,
    loose: [128]pack.Loose,
    region_count: u32,
    regions: [64]pack.Region,
    plants: [max_plants]Plant,
    /// What the game says about each piece of the world, by its name in the list. Zeros where it says nothing.
    pieces: Shares,
    /// What can be heard.
    sounds: Sounds,
    ledger: Ledger,

    pub fn leftMarks(self: *const Shared) []const gpu.Mark {
        return self.marks[0..@min(self.mark_count, max_marks)];
    }

    pub fn namedScans(self: *const Shared) []const Scan {
        return self.scans[0..@min(self.scan_count, max_scans)];
    }

    pub fn fontFiles(self: *const Shared) []const File {
        return self.fonts[0..@min(self.font_count, max_fonts)];
    }

    pub fn pictureFiles(self: *const Shared) []const File {
        return self.pictures[0..@min(self.picture_count, max_pictures)];
    }

    /// Before the game says what is in the next picture.
    pub fn clearPieces(self: *Shared) void {
        inline for (comptime std.meta.fieldNames(Shares)) |name| @field(self.pieces, name).clear();
    }

    pub fn movingThings(self: *const Shared) []const physics.TurnedBox {
        return self.things[0..@min(self.thing_count, max_things)];
    }

    /// What of the map stops movement and rays.
    pub fn map(self: *const Shared) pack.Solids {
        return .{
            .list = self.solids[0..self.solid_count],
            .planes = self.planes[0..self.plane_count],
            .groups = self.solid_groups[0..self.solid_group_count],
        };
    }

    /// Everything that stops movement and rays: the map, what moves in it, and what the pieces of the world put into it.
    pub fn walls(self: *Shared) Walls {
        var all: Walls = undefined;
        all[0] = self.map();
        all[1] = .{ .list = self.movingThings() };
        inline for (names_with_walls, 2..) |name, place| all[place] = @field(self.pieces, name).walls();
        return all;
    }

    /// The same without what moves.
    pub fn wallsThatStay(self: *Shared) Walls {
        var all = self.walls();
        all[1] = .{};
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
        if (self.box_count == max_boxes) return;
        self.boxes[self.box_count] = .{
            .center = center,
            .yaw = turned.yaw,
            .size = size,
            .color = rgb(color),
            .pitch = turned.pitch,
            .roll = turned.roll,
            .painter = painter,
        };
        self.box_count += 1;
    }
};

/// As 0xBBGGRR.
pub fn rgb(color: V3) u32 {
    const shown = std.math.clamp(color, math.splat(0), math.splat(1)) * math.splat(255);
    const bytes: @Vector(3, u32) = @intFromFloat(shown);
    return bytes[0] | bytes[1] << 8 | bytes[2] << 16;
}
