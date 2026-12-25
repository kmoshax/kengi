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
    /// Boards in a frame of thicker ones.
    framed = 7,
    boards = 8,
    /// Painted metal with ribs around it.
    ribbed = 9,
    /// Wire with holes between.
    netting = 10,
    tiles = 11,
    sand = 12,
    rock = 13,
    grass = 14,
    bark = 15,
    leaves = 16,
    glass = 17,
    water = 18,
    _,

    pub fn hasHoles(self: Surface) bool {
        return self == .netting;
    }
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

/// Pictures of a real material, by their numbers, and what is known about them. Or a painted picture, which says what is where, over
/// scans that say everything small.
pub const Scan = extern struct {
    /// Colour, and how high it is there. Where there can be holes, whether there is something at all. For a painted picture, whether
    /// its second scan is there.
    color: u32,
    /// Which way it looks, to the right and up. A painted picture may have none, and then it is `no_picture`.
    normal: u32,
    /// How rough it is, and how open to the sky. For leaves, how much light comes through.
    rest: u32,
    order: Order,
    /// Of all its colours, after they were dyed.
    average: [3]f32,
    /// By their places in `Frame.scans`: what lies under a painted picture, or `no_scan`, and under its second thing.
    over: u32 = no_scan,
    /// What each colour of its pictures is multiplied with.
    dye: [3]f32,
    second: u32 = no_scan,
    /// How many times it fits into a metre, from left to right and from bottom to top.
    per_metre: [2]f32,
    /// Whether there is nothing in some places.
    has_holes: u32 = 0,
    unused: u32 = 0,
};
pub const no_scan = 0xffffffff;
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

/// A flat rectangle on the screen. The middle is 0, and the screen is 1 high with up as plus.
pub const Panel = extern struct { center: [2]f32, size: [2]f32, color: [3]f32, unused: u32 = 0 };

/// Something soft in the air, from `begin` to `end`, where it comes to a point: smoke, fire, or the way of something very fast.
pub const Puff = extern struct {
    begin: [3]f32,
    width: f32,
    end: [3]f32,
    /// How much of what is behind it cannot be seen, from 0 to 1. What shines hides nothing.
    thickness: f32,
    color: [3]f32,
    shines: u32,
};

/// Where something went into a wall. `away` points out of the wall.
pub const Mark = extern struct { at: [3]f32, width: f32, away: [3]f32, unused: u32 = 0 };

/// Light arriving at one point. `side` holds how it changes with direction: x, y, z. The w parts hold the usual
/// distance to a wall the same way. `ahead` and `back` are the exact distances to the level along x, y and z.
/// Together they stop light from leaking through walls.
pub const Probe = extern struct {
    all: [4]f32,
    side: [3][4]f32,
    ahead: [3]f32,
    count: f32,
    back: [3]f32,
    /// Which place it was measured for, because probes may move along with the eye.
    tag: u32,
};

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
    /// Four directions share a number, and each has 255 steps to `reach`.
    sights: At(u32) = .nowhere,
    /// Where it shines to, and the cosine of how far to the side. With -1 it shines everywhere.
    ahead: [3]f32 = .{ 0, -1, 0 },
    narrow: f32 = -1,
};

/// A lamp remembers so many directions along each side of a square.
pub const sight_size = 128;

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
    suns: [shadow_maps][16]f32 = undefined,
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
    /// The probes to measure now.
    first: u32 = 0,
    updates: u32 = 0,
    /// Boxes that never move.
    level: u32 = 0,
    /// How bright the picture is made, and the time that was decided.
    adapted: At(f32) = .nowhere,
    /// Counts mistakes while somebody looks for them.
    broken: At(Broken) = .nowhere,

    /// The first `lasting_lamps` of them are still there in the next picture. The others only flash.
    lamps: At(Lamp) = .nowhere,
    lamp_count: u32 = 0,
    lasting_lamps: u32 = 0,
    /// Where the list of each cell begins, and after them how many places of `lamp_nodes` are taken.
    lamp_lists: At(u32) = .nowhere,
    lamp_nodes: At(LampNode) = .nowhere,

    /// What each piece of the world wants its own shaders to read, by its place in the list.
    pieces: [piece_places]At(u32) = @splat(.nowhere),

    panels: At(Panel) = .nowhere,
    /// No panel is higher.
    panel_top: f32 = -1,
    panel_count: u32 = 0,
    /// The first probe in each direction.
    window: [3]i32 = @splat(0),
    /// How much dust is in the air, from 0 to 1.
    dust: f32,
    /// The light of the sun or the moon.
    sun_light: [3]f32,
    /// How much color the film in the camera shows: 1 is natural.
    colourfulness: f32,
    /// The part of the picture that is used.
    drawn: [2]u32 = @splat(0),

    /// Below the horizon, where nothing is built.
    ground: [3]f32 = @splat(0),
    /// How much of the light a probe finds replaces what it knew.
    fresh: f32 = 0,
    /// So many steps before the last probe, the light of the open land takes over.
    border: f32 = 0,
    /// The light on open land, far from everything.
    open: At(Probe) = .nowhere,
    murk: Murk = .{},
    air: Air,
    /// One for each of `air_heights`.
    scattered: At(Scattered) = .nowhere,

    puffs: At(Puff) = .nowhere,
    marks: At(Mark) = .nowhere,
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

/// Points of the picture whose light is not a number, and where one of them is in the world. And how often a lamp found no room in the
/// list of a cell.
pub const Broken = extern struct { count: u32 = 0, at: [3]f32 = @splat(0), lost_lamps: u32 = 0 };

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
};

/// Pictures the shaders write.
pub const Written = enum(u32) { screen, hdr_written, air_written, glow_written, glow_wide_written, glow_widest_written, behind_written, sky_written, gathered_written, other_gathered_written };

/// Places for each of the two. Every one is filled, because a shader may only declare places that hold something.
pub const picture_places = 15;

/// The most pieces that the world can be made of.
pub const piece_places = 8;
