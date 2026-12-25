//! What the shaders of water read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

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

/// How much of the waves arrives is known for places on a square grid around the middle of the world.
pub const reach_side = 128;
pub const reach_spacing = 4;

/// Quads along one side of a patch.
pub const patch_quads = 16;

/// How far a patch is away at least, counted in its own size.
pub const patch_distance = 2;

/// All water in one picture.
pub const Sea = extern struct {
    color: [3]f32,
    level: f32,
    /// The share of each colour that is lost on every metre.
    thickness: [3]f32,
    /// Seconds. It begins again now and then, when all waves do.
    clock: f32,
    waves: At(Wave),
    squares: At(Square),
    /// One byte for each place, four in each number.
    reach: At(u32),
    patches: At(Patch),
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
    /// The numbers of its pictures: how the group moves the water, if it lifts anything, and how it catches the light. The
    /// shader that makes them writes them to memory first.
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
    unused: u32 = 0,
};
