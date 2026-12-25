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

    /// What the GPU chooses for the picture, and after it for each shadow map.
    chosen: At(Chosen),
    kinds: At(Kind),
    /// Of all kinds.
    highest: f32,
    unused: u32 = 0,
    /// The light above the grass, at every corner of the squares around the eye.
    lights: At(Around),
    /// The first of the squares around the eye.
    corner: [2]i32,
};

/// What is to be drawn in the picture or in a shadow map.
pub const Chosen = extern struct {
    draws: At(Draw),
    /// Tiles where trees can be seen, and before them how many there are.
    tiles: At(u32),
    trees: At(Tree),
    /// For each of the `draws`, one part after the other: bunches of blades, leaves or sticks.
    bunches: At(u32),
    /// So many fit into each part of `bunches`, and into `trees`.
    bunch_room: u32,
    tree_room: u32,
};

/// A plant of its usual size has this number in its square.
pub const size_parts = 160;

/// No tree stands nearer than this to the edge of its square, counted in squares.
pub const margin = 0.1;

/// Squares along each side of a tile.
pub const tile_squares = 16;

/// A tree that was chosen.
pub const Tree = extern struct {
    at: [3]f32,
    size: f32,
    /// The cosine and the sine of how far it is turned.
    turn: [2]f32,
    kind: u32,
    model: u32,
    /// How many of its leaves are drawn, and how much larger they are for it.
    leaves: f32,
    larger: f32,
    /// How crowded it stands, from 0 to 1, and where there is more room.
    crowded: f32,
    room: [2]f32,
    /// How wide it is, compared with one that stands alone.
    narrow: f32,
    far: f32,
    unused: [3]u32,
};

/// One kind of tree or bush, or whatever else has branches.
pub const Kind = extern struct {
    models: At(Model),
    model_count: u32,
    leaf_form: LeafForm,
    leaf_length: f32,
    leaf_width: f32,
    /// So many leaves sit together at each place.
    together: u32,
    /// How far they bend down to their tip.
    limp: f32,
    leaf_color: [3]f32,
    leaf_rough: f32,
    bark_color: [3]f32,
    /// How deep the furrows of the bark are, and how many go around.
    furrow: f32,
    /// How easily the wind moves it, from 0 to 1.
    sways: f32,
    /// Of the largest model.
    height: f32,
    reach: f32,
    unused: u32 = 0,
};

pub const LeafForm = enum(u32) { oval, pointed, lobed, long, needle };

/// One plant of a kind. Every kind has a few, and they stand turned and in several sizes.
pub const Model = extern struct {
    sticks: At(Stick),
    sprays: At(Spray),
    stick_count: u32,
    spray_count: u32,
    height: f32,
    reach: f32,
    leaves_from: f32,
    unused: u32 = 0,
};

/// A piece of a stem or a branch.
pub const Stick = extern struct {
    from: [3]f32,
    from_radius: f32,
    to: [3]f32,
    to_radius: f32,
    /// Directions in 16 bits for each of two numbers.
    from_way: u32,
    to_way: u32,
};

/// A place where leaves sit.
pub const Spray = extern struct {
    at: [3]f32,
    way: u32,
    /// How much of the sky it sees, from 0 to 1.
    open: f32,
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
pub const Around = extern struct { color: [3]f32 = @splat(0), unused: u32 = 0 };

/// Metres along each side of a square.
pub const square = 4;

/// So many squares around the eye have blades, along each side.
pub const near_squares = 72;

/// Blades or leaves that are drawn together, and leaves of trees far away. They are scattered over the whole square or the whole tree.
pub const bunch = 64;
pub const small_bunch = 8;

/// One thing after the other that the GPU counts by itself. Vulkan calls it VkDrawIndexedIndirectCommand.
pub const Draw = extern struct {
    indices: u32,
    count: u32 = 0,
    first_index: u32 = 0,
    first_vertex: i32 = 0,
    first: u32 = 0,
};

/// Blades and leaves are strips of so many pieces, and the last one ends in a point. Those farther away have fewer.
pub const pieces_near = 4;
pub const pieces_far = 2;

/// Sides of a stick that is thick on the screen and of one that is thin, and how many are drawn together.
pub const round_sides = 14;
pub const thin_sides = 4;
pub const round_sticks = 8;
pub const thin_sticks = 32;

/// The place of each in `Chosen.draws`.
pub const Drawn = enum(u32) { blades_near, blades_far, leaves_near, leaves_middle, leaves_far, sticks_round, sticks_thin };
pub const drawn_count = 7;

/// Trees are in so many of the shadow maps, beginning with the finest. In the others one texel is as large as a tree.
pub const shadow_maps_with_trees = 4;
