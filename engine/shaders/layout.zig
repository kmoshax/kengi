//! Everything the GPU reads, described once. tools/shaders.zig writes the same structs and numbers for the shaders
//! while building, and scene/authoring/layout.ts reads them to write files, so the three can never differ.
//!
//! Keep the fields packed the way a shader sees them: three numbers and then one more fill a row of 16 bytes.

/// Where a list of `T` lies in the GPU's memory.
pub fn At(comptime T: type) type {
    return enum(u64) {
        nowhere = 0,
        _,

        pub const Item = T;

        /// The place `n` items further on.
        pub fn plus(self: @This(), n: usize) @This() {
            return @fromBackingInt(@backingInt(self) + n * @sizeOf(T));
        }

        /// The same place, to be read as something else.
        pub fn as(self: @This(), comptime Other: type) At(Other) {
            return @fromBackingInt(@backingInt(self));
        }
    };
}

/// How light behaves on something solid.
pub const Nature = enum(u32) {
    plain,
    /// Grows, and lets light through to its other side.
    thin,
    /// The same within a tree, which knows how much of the sky each of its places sees. `open` counts all that is in the way.
    crown,
    /// Sends light by itself, and takes none from others.
    shining,
};

/// What things are made of. Map files hold these numbers, so an old one never changes.
pub const Surface = enum(u32) {
    plaster = 0,
    brick = 1,
    concrete = 2,
    planks = 3,
    metal = 4,
    gravel = 5,
    soil = 6,
    tiles = 11,
    sand = 12,
    rock = 13,
    grass = 14,
    bark = 15,
    leaves = 16,
    glass = 17,
    water = 18,
    /// Metal that somebody looks after, so it never rusts.
    steel = 19,
    /// Milk glass with light behind it. Its tint is the light that comes out, and can be more than 1.
    lamp = 20,
    /// An old window with a room behind it, of which its tint is all that one sees.
    pane = 21,
    /// Whatever has one colour and still all of it, such as paint and cloth.
    dull = 22,
    /// The same with a shine, such as plastic, marble and the paint of a car.
    glossy = 23,
    _,
};

pub const Material = extern struct { tint: [3]f32, kind: Surface };

/// From here on a surface is not made from numbers: it is the scan of a real one, by its place in `Frame.scans`.
pub const first_scan = 256;

/// How the parts of a scan belong together.
pub const Order = enum(u32) {
    /// Any part of it may be moved and turned.
    no_order = 0,
    /// It has a way to go, such as wood: it may be moved, but not turned.
    grain = 1,
    /// Straight rows, such as planks and bricks: it stays as it is.
    rows = 2,
};

/// What the fourth number of the colours of a scan says.
pub const Fourth = enum(u32) {
    /// How high it is there.
    heights = 0,
    /// Whether there is something at all.
    covers = 1,
    /// How much of it is bare metal, whose colour is that of what it mirrors.
    metals = 2,
    /// The same as `covers`, for leaves: light comes through them, and they shine on both sides.
    covers_leaves = 3,
};

/// Pictures of a real material, by their numbers, and what is known about them. Or a painted picture, which says what is where, over
/// scans that say everything small.
pub const Scan = extern struct {
    /// Colour, and what `fourth` says. For a painted picture, whether its second scan is there, or its glass.
    color: u32,
    /// Which way it looks, to the right and up. A painted picture may have none, and then it is `no_picture`.
    normal: u32,
    /// How rough it is, and how open to the sky. For leaves, how much light comes through.
    rest: u32,
    order: Order,
    /// Of all its colours, after they were dyed.
    average: [3]f32,
    /// By their places in `Frame.scans`: what lies under a painted picture, or `no_scan`, and under its second thing, which can
    /// also be `old_glass`.
    over: u32 = no_scan,
    /// What each colour of its pictures is multiplied with.
    dye: [3]f32,
    second: u32 = no_scan,
    /// How many times it fits into a metre, from left to right and from bottom to top.
    per_metre: [2]f32,
    fourth: Fourth = .heights,
    /// How many times as bright as its picture its glass is, because there is light behind it.
    shining: f32 = 0,
};
pub const no_scan = 0xffffffff;
pub const old_glass = 0xfffffffe;
pub const no_picture = 0xffffffff;

/// One box to draw.
pub const Box = extern struct {
    center: [3]f32,
    yaw: f32,
    size: [3]f32,
    /// Red, green, blue as 0xBBGGRR.
    color: u32,
    /// Tilts the front, which looks along -z, upward.
    pitch: f32 = 0,
    /// Leans it to the left.
    roll: f32 = 0,
    /// Which thing drew it. It is the same from one picture to the next.
    painter: u32 = 0,
    unused: u32 = 0,
};

/// Where a box was in the last picture.
pub const BoxBefore = extern struct { center: [3]f32, yaw: f32, pitch: f32, roll: f32 };

pub const Vertex = extern struct {
    position: [3]f32,
    color: u32,
    normal: [3]f32,
    joints: [4]u8,
    uv: [2]f32,
    weights: [4]u8,
    /// Which way the place is open and how much of it, in four bytes. Only people fill this in.
    open: u32 = 0,
};

/// What happens to the whole picture on its way to the screen, as the game wants it.
pub const Lens = extern struct {
    /// How long the film sees the light. 0 is black, 1 as the eye would have it, and much more is white.
    exposure: f32 = 1,
    /// From 0 to 1, where only the largest shapes are left.
    blur: f32 = 0,
    /// 0 is gray.
    color: f32 = 1,
    /// How much darker the corners are than the middle.
    edges: f32 = 1,
    /// How much of the light of the world falls on flat pictures with a relief.
    on_reliefs: f32 = 1,
};

/// What a flat thing is: a box or an arc, a letter of a font, an outline that the game has drawn itself, or a picture.
pub const FlatShape = enum(u32) { box, arc, letter, drawn, picture, band };

/// Something flat on the picture, whose middle is 0. The picture is 1 high, and up is plus.
pub const Flat = extern struct {
    /// The middle of a box or an arc. For a letter, where it begins on its line.
    at: [2]f32,
    /// What is to the right for the thing itself, 1 long. The middle of an arc is there.
    along: [2]f32,
    /// Half of its width and height. For an arc, how far away the middle of its line is and half of how wide that is. For an outline, how
    /// long one step of its numbers is.
    half: [2]f32,
    /// How round the corners are.
    corner: f32 = 0,
    /// The edge fades over this length. 0 is as sharp as the picture can be.
    soft: f32 = 0,
    /// Only a line of this width is left of a box, inside its edge. 0 is a full one.
    border: f32 = 0,
    /// Half of the angle of an arc. A whole ring has pi.
    open: f32 = 0,
    shape: FlatShape,
    /// Which letter, outline or picture it is.
    number: u32 = 0,
    /// The picture of its relief. 0 is none.
    relief: u32 = 0,
    /// A band is wound around the inside of a drum and seen through a window. This is what stands in the middle of the window, and half of what
    /// is seen of the drum. When nothing is, the whole band lies flat in the window.
    turned: f32 = 0,
    seen: f32 = 0,
    /// Its colours at the lower and at the upper end, as 0xAABBGGRR. AA is how much of what is behind it cannot be seen.
    low_color: u32,
    high_color: u32,
    /// Nothing of it is seen outside of this box: its middle, and half of its size. It fades there over `window_soft`.
    window: [4]f32 = .{ 0, 0, 1e3, 1e3 },
    window_soft: [2]f32 = .{ 0, 0 },
};

/// A small light over the picture, at which only things with a relief are lit up.
pub const FlatLamp = extern struct { at: [2]f32, reach: f32, unused: u32 = 0, color: [3]f32, also_unused: u32 = 0 };

/// A closed shape. Its corners are in steps, as its curves are.
pub const Outline = extern struct {
    low: [2]f32,
    high: [2]f32,
    /// It is cut into so many bands of the same size, first from bottom to top and then from left to right.
    rows: u32,
    columns: u32,
    /// The first of them.
    first: u32,
    unused: u32 = 0,
};

/// The curves that touch a band, the one that reaches farthest first.
pub const Band = extern struct { first: u32, count: u32 };

/// Each place is two whole numbers of 16 bits.
pub const Curve = extern struct { begin: u32, via: u32, end: u32 };

/// Where shapes lie.
pub const Outlines = extern struct { shapes: At(Outline) = .nowhere, bands: At(Band) = .nowhere, curves: At(Curve) = .nowhere };

/// Something soft in the air, from `begin` to `end`, where it comes to a point: smoke, fire, or the way of something very fast.
pub const Puff = extern struct {
    begin: [3]f32,
    width: f32,
    end: [3]f32,
    /// How much of what is behind it cannot be seen, from 0 to 1. What shines hides nothing.
    thickness: f32,
    color: [3]f32,
    kind: PuffKind,
};
pub const PuffKind = enum(u32) { smoke, glow, flame };

/// An eye is used to the picture as a whole, and each part of it a little to the light that is there.
pub const Adapted = extern struct {
    /// How bright the picture is made, and the time that was decided.
    exposure: f32,
    time: f32,
    /// How bright the picture is on average, in steps of twice as much.
    average: f32,
    unused: f32 = 0,
    /// For each area of the picture and each brightness: how much of the area is about that bright, and that times how bright exactly.
    areas: [area_rows * area_columns * area_steps][2]f32,
    /// The same, each mixed with what is beside it.
    around: [area_rows * area_columns * area_steps][2]f32,
};

pub const area_columns = 32;
pub const area_rows = 18;
pub const area_steps = 24;

/// Light arriving at one point. `side` holds how it changes with direction: x, y, z. The w parts hold the usual
/// distance to a wall the same way. `ahead` and `back` are the exact distances to the level along x, y and z.
/// Together they stop light from leaking through walls.
pub const Probe = extern struct {
    all: [4]f32,
    side: [3][4]f32,
    ahead: [3]f32,
    /// The smaller, the sooner it is its turn: fewer times, or longer ago.
    measured: u32,
    back: [3]f32,
    /// Which place it was measured for, because probes may move along with the eye. With `inside_something` nobody uses it.
    tag: u32,
};

/// Added to the tag of a probe that stands in a wall or below the ground.
pub const inside_something = 1 << 31;
/// `Probe.measured` holds in which picture it was measured last, and from this bit on how often.
pub const measured_times = 24;
/// Nobody counts any further, because then each new measurement changes only so small a part of what is known.
pub const most_times = 24;

/// Every second probe in each direction, and every fourth, stand in for finer ones that are in walls or have not measured yet.
pub const coarsest_step = 4;

/// Something small that gives light in every direction.
pub const Lamp = extern struct {
    position: [3]f32,
    /// How many metres its light goes.
    reach: f32,
    /// The light that falls on a wall one metre in front of it.
    color: [3]f32,
    /// From its middle to its own farthest corner. Nothing this near stands in its way.
    radius: f32 = 0,
    /// How far it sees in every direction, when neither it nor the walls around it ever move. Without this, rays find out.
    /// `sights.slang` knows what the numbers say.
    sights: At(u32) = .nowhere,
    /// Where it shines to, and the cosine of how far to the side. With -1 it shines everywhere.
    ahead: [3]f32 = .{ 0, -1, 0 },
    narrow: f32 = -1,
    /// Nearer than this its light hardly grows any more, because it does not come from a single point.
    width: f32 = 0.22,
    unused: u32 = 0,
};

/// A lamp remembers so many directions along each side of a square.
pub const sight_size = 128;
/// In metres. Whatever is nearer to a lamp counts as if it were here.
pub const nearest_sight = 0.2;

/// Around the eye the world is cut into cells, and each knows the lamps that reach into it. There are a few sizes of cells, and each one
/// is twice as large as the one before.
pub const lamp_cell_sizes = 4;
pub const smallest_lamp_cell = 1.5;
/// Cells of each size, along the ground and up.
pub const lamp_cells_wide = 32;
pub const lamp_cells_high = 16;
pub const lamp_cells = lamp_cell_sizes * lamp_cells_wide * lamp_cells_high * lamp_cells_wide;
/// All lamps of all cells together. The first place stands for the end of a list.
pub const lamp_nodes = 1 << 19;

/// The lamps that reach into one cell.
pub const LampList = extern struct {
    /// Its place among the nodes, or 0 where there is none.
    first: u32,
    /// No place of the cell gets more light than this from all of them together, however it is turned. Counted in `light_steps`.
    most: u32,
};
/// So many are the light on a wall one metre in front of a lamp of strength 1.
pub const light_steps = 4096;

/// One lamp in the list of a cell, and the place of the next one.
pub const LampNode = extern struct { lamp: u32, next: u32 };

/// Something less clear than air, such as water, with a surface that is nearly flat around the eye. The eye may be in it, above it,
/// or see both at once.
pub const Murk = extern struct {
    /// How much of each colour of light comes back from deep inside of it.
    color: [3]f32 = @splat(0),
    /// How high the eye is above the surface, and less than 0 when it is below.
    above: f32 = 1,
    /// The share of each colour that is lost on every metre.
    thickness: [3]f32 = @splat(0),
    unused: u32 = 0,
    /// Straight out of the surface. As long as the way from the eye to where a picture begins.
    away: [3]f32 = @splat(0),
    also_unused: u32 = 0,
};

/// What the air is made of, as on earth (the numbers of Hillaire 2020), for each metre at height 0.
pub const Air = extern struct {
    /// The light of the sun before it meets any air, for a camera that shows it white on a clear afternoon.
    sun: [3]f32 = .{ 5.4, 5.7, 6.2 },
    /// The ground is a ball of this radius.
    earth: f32 = 6360e3,
    /// The gas sends light aside, blue most of all.
    gas: [3]f32 = .{ 5.802e-6, 13.558e-6, 33.1e-6 },
    /// The share it loses on each metre up.
    gas_falls: f32 = 1.0 / 8000.0,
    /// Ozone swallows light, most of it at one height, and none so many metres above and below.
    ozone: [3]f32 = .{ 0.650e-6, 1.881e-6, 0.085e-6 },
    ozone_height: f32 = 25e3,
    /// Droplets and dust send light on nearly straight, and swallow a little of what they take.
    haze_sends: [3]f32,
    haze_falls: f32 = 1.0 / 1000.0,
    haze_takes: [3]f32,
    ozone_reach: f32 = 15e3,
};

/// Light that arrives from all around because the air sent it aside more than once. Only rgb is used.
pub const Scattered = extern struct { light: [4]f32 };

/// The clear sky is measured at so many heights in the air, and in so many directions around and up.
pub const air_heights = 8;
pub const sky_around = 192;
pub const sky_up = 96;

/// So many shadow maps follow the eye. The finest reaches so many metres, and each other one so many times as far as the one before.
pub const shadow_maps = 6;
pub const finest_shadow = 12;
pub const shadow_growth = 4;

/// What falls from the sky is held back by roofs as light is, so it has shadow maps of its own, seen from where it comes. They follow those
/// of the sun.
pub const roof_maps = 2;
pub const finest_roof = 20;
pub const roof_growth = 10;
/// What is drawn in front of everything throws its shadow only on itself, through a last and very fine map. It reaches so many metres
/// around a place that lies as many ahead of the eye.
pub const front_map = shadow_maps + roof_maps;
pub const front_reach = 0.6;
pub const all_maps = front_map + 1;
/// Metres from the eye toward the light and away from it. Nothing that throws a shadow or gets one is farther away.
pub const shadow_depth = 20000;

/// The picture, and all shadow maps.
pub const views = 1 + all_maps;

/// Triangles that are drawn together or not at all, with a ball around them.
pub const Thing = extern struct {
    middle: [3]f32,
    radius: f32,
    /// It is drawn where a pixel shows at least so many metres, and less than so many. If there are rougher forms of the same thing,
    /// each begins where the finer one ends, and the last one ends where a pixel shows all of it.
    finest: f32 = 0,
    coarsest: f32,
    /// Its corners in the list that is bound.
    first: u32,
    count: u32,
    /// The shaders that draw it get this as the number of the instance.
    number: u32,
    /// Which of `Frame.groups` it belongs to.
    group: u32 = 0,
};

/// Things that are drawn at once.
pub const Group = extern struct {
    first: u32,
    /// It lets something shine through, so its things are drawn in the order that they came in.
    is_clear: u32,
};
pub const most_groups = 128;

/// For each view what is drawn in it, and then what the picture shows although the one before hid it.
pub const choices = views + 1;

/// Into so many parts the picture is divided to remember how far away the farthest thing is in each. Every other level has half as many
/// each way, and the last one two. After them come those of another picture.
pub const farthest_wide = 512;
pub const farthest_high = 256;
pub const farthest_levels = 9;
pub const farthest_numbers = (farthest_wide * farthest_high * 4 - 2) / 3;

/// What the GPU tells itself to draw. Vulkan calls it VkDrawIndexedIndirectCommand.
pub const Draw = extern struct {
    indices: u32,
    count: u32 = 0,
    first_index: u32 = 0,
    first_vertex: i32 = 0,
    first: u32 = 0,
};

/// What falls from the sky, what it has left on the ground, and the clouds that it comes from. Whatever has a share goes from 0 to 1.
pub const Weather = extern struct {
    /// At 1 it is a cloudburst, with 50 mm in an hour.
    rain: f32 = 0,
    snow: f32 = 0,
    /// How wet everything is that has no roof, and how much of it snow covers.
    wet: f32 = 0,
    white: f32 = 0,
    /// Toward where it comes from, 1 long. The wind blows now here and now there, so over a longer time this is nearly straight up.
    toward_sky: [3]f32 = .{ 0, 1, 0 },
    /// What still shows through a closed cover of the sky above.
    shows: f32 = 0,
    /// Which way rain and snow go in a second, and how far they have come so far. That begins again after `falls_again` metres.
    rain_way: [3]f32 = @splat(0),
    /// How much of the sky clouds hide.
    clouds: f32 = 0,
    rain_fallen: [3]f32 = @splat(0),
    /// How near the clouds are to one closed cover, through which no sun comes.
    closed: f32 = 0,
    snow_way: [3]f32 = @splat(0),
    /// The share of the light that is lost on each metre between drops, flakes and grains of sand.
    mist: f32 = 0,
    snow_fallen: [3]f32 = @splat(0),
    /// Whether anything falls or lies there, so that the maps of the roofs are made.
    is_there: u32 = 0,
    /// The light of a closed cover, right above.
    cover: [3]f32 = @splat(0),
    /// The mist begins so many metres from the eye.
    shelter: f32 = 0,
    /// What the cover lets through of each colour, and how much of it is sand, which hides clouds as well.
    lets: [3]f32 = @splat(1),
    sand: f32 = 0,
};

/// Each layer of what falls fills a box around the eye, and each box is so many times as large as the one before.
pub const fall_layers = 3;
pub const finest_fall = 8;
pub const fall_growth = 3;
/// All boxes fit into this, and so do steps of an eighth of the way.
pub const falls_again = 576;
/// The most drops or flakes in one layer, and the most splashes.
pub const most_falling = 8192;
pub const most_splashes = 6144;

/// So many metres from the eye a picture begins.
pub const picture_begins = 0.05;
/// And up to there goes what is drawn in front of everything. See front.slang.
pub const front_ends = 0.3;

/// The picture before this one.
pub const Before = extern struct {
    view: [16]f32 = @splat(0),
    offset: [2]f32 = @splat(0),
    time: f32 = 0,
    /// 0 when nothing in it can be found again, as in the first picture of all.
    is_known: u32 = 0,
};

/// All that is the same for a whole picture.
pub const Frame = extern struct {
    /// From the world to the screen.
    view: [16]f32,
    /// How far everything on the screen is moved aside. It is less than a pixel, and another one in each picture, so that together they
    /// know what is between the pixels.
    offset: [2]f32 = @splat(0),
    /// Another number from 0 to 1 in each picture, for whatever chance decides.
    turn: f32 = 0,
    unused: f32 = 0,
    before: Before = .{},
    /// From the world to each of the shadow maps.
    suns: [all_maps][16]f32 = undefined,
    eye: [3]f32,
    time: f32,
    /// Toward the sun or the moon.
    sun_direction: [3]f32,
    /// How high the real sun is, from -1 to 1.
    day: f32,
    right: [3]f32,
    tan_x: f32,
    up: [3]f32,
    tan_y: f32,
    forward: [3]f32,
    /// How much of a shadow map one of its texels is.
    shadow_texel: f32 = 0,
    boxes: At(Box) = .nowhere,
    boxes_before: At(BoxBefore) = .nowhere,
    probes: At(Probe) = .nowhere,
    /// Probes in each direction, metres between them, and where the first one is.
    grid: [3]i32 = @splat(0),
    spacing: f32 = 0,
    corner: [3]f32 = @splat(0),
    tick: u32 = 0,
    /// Boxes that light can hit.
    traced: u32 = 0,
    /// Probes to measure now, among those around the eye.
    near_updates: u32 = 0,
    near: [3]i32 = @splat(0),
    near_count: [3]i32 = @splat(0),
    /// And among all, of which only every so many-th counts: the first in this picture.
    far_updates: u32 = 0,
    far_first: u32 = 0,
    far_step: i32 = 1,
    /// Boxes that never move.
    level: u32 = 0,
    /// What the eye is used to.
    adapted: At(Adapted) = .nowhere,
    /// Counts mistakes while somebody looks for them.
    broken: At(Broken) = .nowhere,

    /// The first `lasting_lamps` of them are still there in the next picture. The others only flash.
    lamps: At(Lamp) = .nowhere,
    lamp_count: u32 = 0,
    lasting_lamps: u32 = 0,
    /// One for each cell. After them, `first` says how many places of `lamp_nodes` are taken.
    lamp_lists: At(LampList) = .nowhere,
    lamp_nodes: At(LampNode) = .nowhere,

    /// What may be drawn. Each of the `choices` has room for a draw of each, and says for each group how many there are.
    things: At(Thing) = .nowhere,
    groups: At(Group) = .nowhere,
    draws: At(Draw) = .nowhere,
    group_counts: At(u32) = .nowhere,
    thing_count: u32 = 0,
    /// The depths of `farthest_numbers` parts of the picture, for two pictures.
    farthest: At(f32) = .nowhere,

    /// What each piece of the world wants its own shaders to read, by its place in the list.
    pieces: [piece_places]At(u32) = @splat(.nowhere),

    flats: At(Flat) = .nowhere,
    flat_lamps: At(FlatLamp) = .nowhere,
    flat_lamp_count: u32 = 0,
    flats_unused: u32 = 0,
    /// How many pixels the finished picture has.
    picture: [2]f32 = .{ 1, 1 },
    /// Of all fonts, and those that the game has drawn for this picture.
    letters: Outlines = .{},
    drawn_shapes: Outlines = .{},
    lens: Lens = .{},
    /// The first probe in each direction.
    window: [3]i32 = @splat(0),
    /// How much dust is in the air, from 0 to 1.
    dust: f32,
    /// The light of the sun or the moon.
    sun_light: [3]f32,
    /// How much color the film in the camera shows: 1 is natural.
    colourfulness: f32,
    /// How much of each colour of light the film takes in.
    takes: [3]f32,
    /// The part of the picture that is used.
    drawn: [2]u32 = @splat(0),

    /// Below the horizon, where nothing is built.
    ground: [3]f32 = @splat(0),
    /// At least so much of what a probe knew is replaced by the light it finds.
    fresh: f32 = 0,
    /// So many steps before the last probe, the light of the open land takes over.
    border: f32 = 0,
    /// The light on open land, far from everything.
    open: At(Probe) = .nowhere,
    murk: Murk = .{},
    air: Air,
    weather: Weather = .{},
    /// One for each of `air_heights`.
    scattered: At(Scattered) = .nowhere,

    puffs: At(Puff) = .nowhere,
    scans: At(Scan) = .nowhere,
    /// Points along each side of `heights`.
    heights_side: u32 = 0,
    /// How high the ground is, for whatever stands on it. Nowhere when no piece of the world has any.
    heights: At(f32) = .nowhere,
    /// The colour of a blade of grass, for the ground as well as for what grows on it.
    grass: [3]f32 = @splat(0),
    /// So far away the last blades are drawn. From there on the ground itself looks like grass.
    blades_end: f32 = 0,
};

/// Metres between two points of `Frame.heights`. The middle one is at x 0 and z 0.
pub const heights_apart = 4;

/// What changes from one thing to the next while drawing.
pub const Push = extern struct {
    frame: At(Frame),
    /// Which thing it is, and what else has to be said about it. Each shader file says what they mean to it.
    numbers: [2]u32 = @splat(0),
    thing: u32 = 0,
    /// 0 while the picture is drawn, and from 1 on the number of a shadow map.
    view: u32 = 0,
};

/// What went wrong in one picture.
pub const Broken = extern struct {
    /// Points whose light is not a number, and where one of them is in the world.
    count: u32 = 0,
    at: [3]f32 = @splat(0),
    /// How often a lamp found no room in the list of a cell.
    lost_lamps: u32 = 0,
    /// Which parts of the picture are so bright or so dark that nothing can be told apart there.
    burnt: f32 = 0,
    black: f32 = 0,
};

/// Pictures the shaders read, by number.
pub const Read = enum(u32) {
    hdr,
    shadow_map,
    depth,
    color_read,
    nature_read,
    facing_read,
    moved_read,
    air_read,
    glow_read,
    glow_wide_read,
    glow_widest_read,
    behind,
    sky_read,
    /// All pictures so far in one. They take turns: one is read while the other is written.
    gathered_read,
    other_gathered_read,
    finished_read,
    /// What falls before everything else, which is new in each picture. Its colours are multiplied already by how much they hide.
    falling_read,
};

/// Pictures the shaders write.
pub const Written = enum(u32) { screen, hdr_written, air_written, glow_written, glow_wide_written, glow_widest_written, behind_written, sky_written, gathered_written, other_gathered_written, finished_written };

/// Places for each of the two. Every one is filled, because a shader may only declare places that hold something.
pub const picture_places = 17;

/// The most pieces that the world can be made of.
pub const piece_places = 8;
