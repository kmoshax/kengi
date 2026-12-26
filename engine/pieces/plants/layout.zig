//! What the shaders of plants read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

pub const stops_rays = true;

/// Everything that grows, for its own shaders.
pub const Plants = extern struct {
    /// What grows in each square, with 8 bits for each part of `Square` in plants.zig.
    squares: At(u32),
    /// Along each side of the hills. Zero without any.
    side: u32,
    /// Blades on a square metre right in front of the eye.
    dense: f32,
    herbs: At(Herb),
    swards: At(Sward),

    /// What the GPU chooses for the picture, and after it for each shadow map.
    chosen: At(Chosen),
    /// The crowns over each square, as rays see them. rays.slang says how they are packed.
    roofs: At(u32),
    /// What a map puts somewhere.
    placed: At(Placed),
    kinds: At(Kind),
    stones: At(Stone),
    /// Of all kinds.
    highest: f32,
    /// Along each side of all `roofs`, and how many metres each of them has.
    roofs_side: u32,
    roof_size: f32,
    /// No crown is lower or higher.
    roofs_from: f32,
    roofs_to: f32,
    unused: u32 = 0,
    /// The first of the squares around the eye.
    corner: [2]i32,
    patches: At(Patch),
    /// Bunches of blades that may be seen. Before them are the groups to run for them, and how many blades came out of them near the eye
    /// and farther away.
    sown: At(u32),
    /// Those near the eye come from the front, behind their room are scanned stalks, and those farther away come from the back.
    blades: At(Blade),
};

/// A blade in the picture, as it stands in the wind. Two numbers share each `u32`.
pub const Blade = extern struct {
    root: [3]f32,
    stands: Stands,
    stood: Stands,
    length_and_blue: u32,
    red_and_green: u32,
    /// How much wider it is drawn, and how high the grass is around it.
    wider_and_around: u32,
    leaf_turn_and_herb: u32,
    unused: u32 = 0,
};

/// How the wind bends a blade now, or did in the last picture: which way, how far from upright at its root, and how much farther at
/// its tip.
pub const Stands = extern struct { turn_and_lean: u32, bend: u32 };

/// The first bunch in `Plants.sown`.
pub const first_sown = 8;
pub const near_blades = 4;
pub const far_blades = 5;
/// See `shareOfBlades`.
pub const blades_share = 6;
pub const near_stalks = 7;
/// No more groups of a compute shader can run at once.
pub const most_sown = (1 << 16) - 1;
pub const most_near_blades = 3 << 16;
pub const most_stalks = 1 << 13;
pub const most_blades = 5 << 17;

/// What grows on one square metre around the eye.
pub const Patch = extern struct {
    /// How often each herb of its sward stands there, counted together with those before it, with 8 bits for each.
    chances: [2]u32,
    /// With 8 bits for each: the sward, how thick it is, how high it grows, and how far wind and rain have pressed it down.
    growth: u32,
    /// What its green is multiplied with, up to `most_tint`, with 8 bits for each colour.
    tint: u32,
};

pub const most_tint = 2;

/// What is to be drawn in the picture or in a shadow map.
pub const Chosen = extern struct {
    draws: At(gpu.Draw),
    /// Tiles where trees can be seen, and before them how many there are.
    tiles: At(u32),
    trees: At(Tree),
    /// For each of the `draws`, one part after the other: bunches of leaves or sticks, or whole things.
    bunches: At(u32),
    /// Where each of these parts begins, and where the last one ends. Blades have none.
    parts: [drawn_count + 1]u32,
    /// So many fit into `trees`.
    tree_room: u32,
};

/// A plant that a map puts somewhere.
pub const Placed = extern struct {
    foot: [3]f32,
    size: f32,
    /// The cosine and the sine of how far it is turned.
    turn: [2]f32,
    /// Toward the light, for one that stands at an edge.
    room: [2]f32,
    /// One of the ways to stand.
    stand: u32,
    kind: u32,
    unused: [2]u32 = @splat(0),
};

/// A rock, which stones.slang makes from numbers.
pub const Stone = extern struct {
    width: f32,
    /// How far it stands out of the ground.
    height: f32,
    /// 0 has just broken, and 1 is as round as a pebble.
    worn: f32,
    unused: u32 = 0,
    material: gpu.Material,
};

pub const most_kinds = 16;
pub const most_stones = 8;

/// So many flat pieces broke off a rock.
pub const stone_sides = 8;

/// How high the middle of a rock is, as a part of what stands out of the ground.
pub const stone_sunk = 0.05;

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
    /// How large its body is: up to 1 it grows within the crown, and up to 2 from there to its rim.
    body: f32,
    /// How wide it is, compared with one that stands alone.
    wide: f32,
    far: f32,
    /// -1 for a mirrored one, so that each model looks like two, and otherwise 1.
    mirrored: f32,
};

/// One kind of tree or bush, or whatever else has branches.
pub const Kind = extern struct {
    /// So many for each way to stand, one after the other: alone, at an edge and inside a forest.
    models: At(Model),
    models_each: u32,
    leaf_form: LeafForm,
    leaf_length: f32,
    leaf_width: f32,
    /// So many leaves sit together at each place.
    together: u32,
    /// How far they bend down to their tip.
    limp: f32,
    leaf_color: [3]f32,
    leaf_rough: f32,
    bark: gpu.Material,
    /// Scanned leaves in rows, for whoever stands close. Its kind is `plaster` when there are none.
    sheet: gpu.Material,
    /// How many leaves the sheet has from left to right and from top to bottom.
    on_sheet: [2]u32,
    /// 1 if their tips point to the left on it, and not up.
    lies_on_sheet: u32,
    /// How easily the wind moves it, from 0 to 1.
    sways: f32,
    /// Of the largest model.
    height: f32,
    reach: f32,
    /// How much light a metre of its crown takes away, as a power of e, and how high up that begins.
    dense: f32,
    leaves_from: f32,
    /// Dead leaves stay on the lowest branches: their colour, and up to which part of the crown they hang.
    withered: [3]f32,
    withers: f32,
    unused: u32 = 0,
};

pub const LeafForm = enum(u32) { oval, pointed, lobed, long };

/// Which way to stand a model grew for. One at an edge has its open side toward +x.
pub const ways_to_stand = 3;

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
    middle: [3]f32,
    unused_too: u32 = 0,
    body: At(BodyCorner),
};

/// A corner of the form inside which hardly any light arrives. From afar it grows to the rim of the crown and stands for its leaves.
pub const BodyCorner = extern struct {
    deep: [3]f32,
    deep_light: u32,
    rim: [3]f32,
    rim_light: u32,
    normal: u32,
};

pub const body_corners = 162;

/// Of the length times the width of a leaf.
pub const leaf_fills = 0.6;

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
    /// How much light reaches it from +x, -x, +y, -y, +z and -z, as the root of a share, in 5 bits each.
    light: u32,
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
    /// How many scanned stalks its sheet has beside each other, or 0 without a sheet.
    stalks: u32,
    sheet: gpu.Material,
};

/// From `leafy` on, a family of them stands on one stem.
pub const Form = enum(u32) { bare, broad, seeded, leafy, flowering, umbel };

/// Herbs that grow together.
pub const Sward = extern struct { first: u32, count: u32 };

pub const most_herbs = 32;
pub const most_swards = 8;
pub const herbs_each = 8;

/// Metres along each side of a square.
pub const square = 4;
/// The same for the crowns of plants that a map puts somewhere, because they may stand along a street.
pub const fine_roof = 2;

/// So many squares around the eye have blades, along each side.
pub const near_squares = 72;

/// Along each side of a square, and of all squares around the eye.
pub const patches_in_square = 4;
pub const near_patches = near_squares * patches_in_square;

/// Blades or leaves that are drawn together, and leaves of trees far away. They are scattered over the whole square or the whole tree.
pub const bunch = 64;
pub const small_bunch = 8;

/// Blades and leaves are strips of so many pieces, and the last one ends in a point. Those farther away have fewer.
pub const pieces_near = 4;
pub const pieces_far = 2;

/// Sides of a stick that is thick on the screen and of one that is thin, and how many are drawn together.
pub const round_sides = 14;
pub const thin_sides = 4;
pub const round_sticks = 8;
/// Of one tree.
pub const most_round_sticks = 64;
pub const thin_sticks = 32;

/// Along each side of the grid that is folded around a rock.
pub const stone_pieces_near = 28;
pub const stone_pieces_far = 8;

/// The place of each in `Chosen.draws`.
pub const Drawn = enum(u32) { blades_near, blades_far, stalks, leaves_near, leaves_middle, leaves_far, sticks_round, sticks_thin, bodies_fine, bodies_middle, bodies_coarse, stones_near, stones_far };
pub const drawn_count = 13;

/// Trees are in so many of the shadow maps, beginning with the finest. In the last one a texel is as large as a tree.
pub const shadow_maps_with_trees = 5;
