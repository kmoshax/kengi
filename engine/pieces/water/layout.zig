//! What the shaders of water read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// Whoever draws it follows what is mirrored and bent on its surface.
pub const stops_rays = false;

pub const group_count = 4;
pub const waves_in_group = 64;

/// Only the first groups are high enough to lift something. The others are a few millimetres high and only catch the light.
pub const lifting_groups = 2;

/// How much of its height every wave also moves the water aside, in percent. It makes crests sharp and troughs wide.
pub const sharpness_percent = 115;
pub const sharpness = @as(f32, sharpness_percent) / 100;

/// One square of waves is so many pixels wide, and there are smaller pictures of it for whoever is far away.
pub const square_side = 256;
pub const square_levels = 9;
pub const square_pixels = (square_side * square_side * 4 - 1) / 3;
pub const square_pixels_at_once = 64;

/// What calm water mirrors is worked out for so many points along each side of the picture.
pub const calm_side = 256;

/// What the shore does to waves is known for so many points along each side of a square.
pub const coast_side = 512;
/// So many of its outermost points fade into the open sea, which is this deep.
pub const coast_fades = 16;
pub const open_sea_depth = 100;

/// Metres of water in which waves begin to feel that a beach is near.
pub const breakers_from = 6;

/// So much of its own height, in percent, the water between two breakers is lower than without any.
pub const breakers_sink_percent = 20;
pub const breakers_sink = @as(f32, breakers_sink_percent) / 100;

/// What a push does to water is known for so many distances up to `ring_far`, and so many ages up to `ring_long`. Both are counted in the
/// size of the push. Its ring is narrower than `ring_begins` at first, and grows by so much, in percent.
pub const ring_places = 128;
pub const ring_ages = 128;
pub const ring_far = 24;
pub const ring_long = 40;
pub const ring_begins = 5;
pub const ring_growth_percent = 45;

/// So many pushes are remembered, and the air that they mixed into the water for so many seconds.
pub const most_pushes = 4096;
pub const air_seconds = 20;

/// Wakes are drawn into maps around the eye with so many points along each side. The next map has points that lie farther apart.
pub const wake_side = 512;
pub const wake_maps = 2;
pub const wake_spacing_cm = 20;
pub const wake_growth = 4;

/// Metres of water, in hundredths, that a wake needs below it, and how steep it gets at most, in percent.
pub const wake_needs_cm = 50;
pub const wake_steep_percent = 60;

/// Quads along one side of a patch.
pub const patch_quads = 16;

/// How far a patch is away at least, counted in its own size.
pub const patch_distance = 2;

/// What the tide leaves out for now: everything nearer to `middle` than `within`. From there on it lifts the sea by `steep` for each metre,
/// as far as it lifts it at all. When that is 0 nothing is left out.
pub const Spared = extern struct { middle: [2]f32 = .{ 0, 0 }, within: f32 = 0, steep: f32 = 0 };

/// One water: the sea, or what fills a pool and ends at its sides.
pub const Body = extern struct {
    color: [3]f32,
    /// Without the tide.
    level: f32,
    /// The share of each colour that is lost on every metre.
    thickness: [3]f32,
    /// How deep a pool is. The sea has a coast instead.
    depth: f32,
    low: [2]f32,
    high: [2]f32,
    /// How much of the height of the waves is here.
    share: f32,
    is_sea: u32,
    /// How far the tide lifts it where nothing is spared.
    risen: f32,
    spared: Spared,
};

/// All water in one picture.
pub const Sea = extern struct {
    bodies: At(Body),
    body_count: u32,
    /// Of the water whose mirror is worked out for the whole picture.
    calm_level: f32,
    /// Seconds. It begins again now and then, when all waves do.
    clock: f32,
    waves: At(Wave),
    squares: At(Square),
    /// How many groups of threads work on the squares: none while no water is seen.
    square_groups: At(u32),
    patches: At(Patch),
    coast: At(CoastPoint),
    /// What calm water mirrors, before it is in `calm_picture`.
    calm: At(Pixel),
    /// What the last pushes left, what one push does, and all maps of wakes, the finest first.
    pushes: At(Push),
    rings: At(f32),
    wakes: [wake_maps]At(Pixel),
    /// Metres between two points of the coast.
    coast_spacing: f32,
    /// Of the large waves, from trough to crest, where all of their height is.
    wave_height: f32,
    /// How high breakers are before they feel the ground, how many came in since everything began, and after how many it begins again.
    breaker_height: f32,
    breaker_beat: f32,
    breaker_count: f32,
    /// The numbers of the picture of foam, and of what calm water mirrors.
    foam_picture: u32,
    calm_picture: u32,
    /// Seconds since the squares were worked out.
    waited: f32,
    /// Seconds from one breaker to the next.
    breaker_pause: f32,
    push_count: u32,
    wake_pictures: [wake_maps]u32,
};

pub const CoastPoint = extern struct {
    /// How deep the water is without waves. Less than 0 on land.
    depth: f32,
    /// When a wave from the open sea is here, counted in waves.
    arrival: f32,
    /// How much of its height is left then.
    share: f32,
    /// Changes slowly from place to place, between 0 and 1.
    chance: f32,
};

/// Something that pushed the water aside a while ago.
pub const Push = extern struct {
    place: [2]f32,
    size: f32,
    /// How deep it pressed the water.
    depth: f32,
    /// Which way it went, in metres per second.
    way: [2]f32,
    /// How much air it mixed into the water, from 0 to 1.
    air: f32,
    /// In seconds.
    age: f32,
};

/// One wave at this moment.
pub const Wave = extern struct {
    /// Radians for each metre.
    way: [2]f32,
    /// From the middle to the crest.
    height: f32,
    /// Where in its turn it is.
    turn: f32,
};

/// Where one group of waves repeats.
pub const Square = extern struct {
    /// Along one side of it.
    axis: [2]f32,
    side: f32,
    /// The numbers of its pictures: how the group moves the water and leaves foam on it, if it lifts anything, and how it catches the
    /// light. The shader that makes them writes them to memory first.
    move_picture: u32 = 0,
    slope_picture: u32 = 0,
    unused: u32 = 0,
    moves: At(Pixel) = .nowhere,
    slopes: At(Pixel) = .nowhere,
};

/// Four numbers of 16 bits.
pub const Pixel = extern struct { low: u32, high: u32 };

/// A piece of the surface: fine near the eye, coarse far away.
pub const Patch = extern struct {
    corner: [2]f32,
    side: f32,
    /// The number of the water that it is a piece of.
    body: u32,
};
