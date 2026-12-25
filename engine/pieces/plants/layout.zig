//! What the shaders of plants read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// Everything that grows, for its own shaders.
pub const Plants = extern struct {
    /// What grows in each square, with 8 bits for each part of `Square` in plants.zig.
    squares: At(u32),
    /// Along each side of the world.
    side: u32,
    /// Blades on a square metre right in front of the eye.
    dense: f32,
    herbs: At(Herb),
    swards: At(Sward),

    /// What the GPU has chosen to draw in this picture.
    draws: At(Draw),
    /// Bunches of blades: the square, counted from `corner`, and which bunch of it.
    bunches: At(u32),
    /// The light above the grass, at every corner of the squares around the eye.
    lights: At(Around),
    /// The first of the squares around the eye.
    corner: [2]i32,
};

/// Something small that grows in great numbers and is made of a thin strip.
pub const Herb = extern struct {
    form: Form,
    /// Of the longest ones, along the blade or the stem.
    length: f32,
    width: f32,
    /// How far from upright it is at the root, and how much farther at the tip.
    lean: f32,
    bend: f32,
    /// Of the leaf, the seed head or the flower on top.
    head: f32,
    /// What it takes of its sward, counted together with those before it, up to 1.
    until: f32,
    /// 0 stands everywhere alike, and 1 only in patches.
    patchy: f32,
    color: [3]f32,
    rough: f32,
    head_color: [3]f32,
    unused: u32 = 0,
};

pub const Form = enum(u32) { bare, seeded, leafy, flowering };

/// Herbs that grow together.
pub const Sward = extern struct { first: u32, count: u32 };

pub const most_herbs = 32;
pub const most_swards = 8;

/// The light that comes from everywhere but the sun.
pub const Around = extern struct { color: [3]f32, unused: u32 = 0 };

/// Metres along each side of a square.
pub const square = 4;

/// So many squares around the eye have blades, along each side.
pub const near_squares = 72;

/// Blades that are drawn together. They stand scattered over the whole square.
pub const bunch = 64;
pub const most_bunches = 1 << 16;

/// One thing after the other that the GPU counts by itself. Vulkan calls it VkDrawIndexedIndirectCommand.
pub const Draw = extern struct {
    indices: u32,
    count: u32 = 0,
    first_index: u32 = 0,
    first_vertex: i32 = 0,
    first: u32 = 0,
};

/// A blade is a strip of so many pieces, and the last one ends in a point. Those farther away have fewer.
pub const pieces_near = 4;
pub const pieces_far = 2;

/// The place of each in `draws`.
pub const Drawn = enum(u32) { blades_near, blades_far };
