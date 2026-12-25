//! Everything the GPU reads, described once. generate.zig writes the same structs and numbers for the shaders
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

/// What things are made of. Map files hold these numbers, so an old one never changes.
pub const Surface = enum(u32) {
    plaster = 0,
    brick = 1,
    concrete = 2,
    planks = 3,
    metal = 4,
    gravel = 5,
    soil = 6,
    crate = 7,
    door = 8,
    barrel = 9,
    fence = 10,
    tiles = 11,
    sand = 12,
    rock = 13,
    grass = 14,
    bark = 15,
    leaves = 16,
    glass = 17,
    water = 18,
    _,
};

pub const Material = extern struct { tint: [3]f32, kind: Surface };

/// How one kind of block looks. Kind 0 is air and has no entry in the game's list.
pub const Kind = extern struct {
    color: [3]f32,
    glow: f32,
    surface: Surface,
    unused: [3]u32 = @splat(0),

    /// Light and eyes go through.
    pub fn clear(self: Kind) bool {
        return self.surface == .glass or self.surface == .water;
    }

    pub fn solid(self: Kind) bool {
        return self.surface != .water;
    }
};

/// One box to draw.
pub const Box = extern struct {
    center: [3]f32,
    yaw: f32,
    size: [3]f32,
    /// Red, green, blue as 0xBBGGRR.
    color: u32,
    /// Tilts the front, which looks along -z, upward.
    pitch: f32 = 0,
    unused: [3]f32 = @splat(0),
};

pub const Vertex = extern struct {
    position: [3]f32,
    color: u32,
    normal: [3]f32,
    joints: [4]u8,
    uv: [2]f32,
    weights: [4]u8,
    unused: u32,
};

/// Part of the tree over the map's triangles. With `count` 0 its two children are at `first` and `first + 1`.
pub const Node = extern struct { low: [3]f32, first: u32, high: [3]f32, count: u32 };

/// A corner, the two edges from it, and the material.
pub const Triangle = extern struct { corner: [3]f32, material: u32, u: [3]f32, unused0: u32 = 0, v: [3]f32, unused1: u32 = 0 };

/// One side of one block.
pub const Face = extern struct {
    /// x, y and z of the block, 8 bits each, then which side.
    place: u32,
    /// The kind, then how open each corner is with 2 bits each, then which edges are round.
    look: u32,

    /// Instead of one of the six sides: a large piece of the water around the world.
    pub const sea = 7;
};

/// A flat rectangle on the screen. The middle is 0, and the screen is 1 high with up as plus.
pub const Panel = extern struct { center: [2]f32, size: [2]f32, color: [3]f32, unused: u32 = 0 };

/// Light arriving at one point. `side` holds how it changes with direction: x, y, z. The w parts hold the usual
/// distance to a wall the same way. `ahead` and `back` are the exact distances to the level along x, y and z.
/// Together they stop light from leaking through walls.
pub const Probe = extern struct {
    all: [4]f32,
    side: [3][4]f32,
    ahead: [3]f32,
    count: f32,
    back: [3]f32,
    /// Which place it was measured for, because probes move along with the eye in a world of blocks.
    tag: u32,
};

pub const Lamp = extern struct { position: [3]f32, reach: f32 };

/// What the eye is in, when it is not clear air. With `thickness` 0 it is.
pub const Murk = extern struct {
    color: [3]f32 = @splat(0),
    /// For each metre.
    thickness: f32 = 0,
    /// What it leaves of the colours behind it.
    leaves: [3]f32 = @splat(1),
    unused: u32 = 0,
};

/// All that is the same for a whole picture.
pub const Frame = extern struct {
    /// From the world to the screen, and from the world to the shadow map.
    view: [16]f32,
    sun: [16]f32,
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
    shadow_texel: f32,
    boxes: At(Box) = .nowhere,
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

    // The map, if there is one.
    vertices: At(Vertex) = .nowhere,
    materials: At(Material) = .nowhere,
    nodes: At(Node) = .nowhere,
    triangles: At(Triangle) = .nowhere,
    lamps: At(Lamp) = .nowhere,
    lamp_count: u32 = 0,
    /// How much of the light a probe finds replaces what it knew.
    fresh: f32 = 0,

    // The world of blocks, if there is one.
    cells: At(u32) = .nowhere,
    kinds: At(Kind) = .nowhere,
    faces: At(Face) = .nowhere,

    panels: At(Panel) = .nowhere,
    /// 1 on a GPU with plenty of speed.
    strong: u32 = 0,
    /// No panel is higher.
    panel_top: f32 = -1,
    /// The world of blocks, in blocks.
    size: [3]i32 = @splat(0),
    panel_count: u32 = 0,
    /// The first probe in each direction.
    window: [3]i32 = @splat(0),
    haze: f32,
    /// The light of the sun or the moon.
    sun_light: [3]f32,
    dust: f32,
    /// The part of the picture that is used.
    drawn: [2]u32 = @splat(0),
    /// How much light takes back of the shade in corners: where it is dark, and where it is bright.
    corner_light: [2]f32 = .{ 0, 0.8 },

    /// Below the horizon, where nothing is built.
    ground: [3]f32 = @splat(0),
    /// From the middle of a lamp to its farthest corner.
    lamp_radius: f32 = 0,
    /// The light where no probe measured it, from below and from above.
    guess_below: [3]f32 = @splat(0),
    unused0: u32 = 0,
    guess_above: [3]f32 = @splat(0),
    unused1: u32 = 0,
    murk: Murk = .{},
};

/// What changes from one thing to the next while drawing.
pub const Push = extern struct {
    frame: At(Frame),
    cast: At(Cast) = .nowhere,
    first_joint: u32 = 0,
    toon_index: u32 = 0,
    /// Which of the pictures of what shines is made.
    glow_level: u32 = 0,
};

/// Pictures the shaders read, by number.
pub const Read = enum(u32) { hdr, shadow_map, depth, air_read, glow_read, glow_wide_read, glow_widest_read };

/// Pictures the shaders write.
pub const Written = enum(u32) { screen, air_written, glow_written, glow_wide_written, glow_widest_written };

/// Places for each of the two. Every one is filled, because a shader may only declare places that hold something.
pub const picture_places = 8;

/// One character in one picture.
pub const Cast = extern struct {
    vertices: At(Vertex),
    toons: At(Toon),
    joints: At(Bone),
    soft: At(Soft),
    soft_first: u32,
    soft_count: u32,
    /// The first of its own pictures.
    picture: u32,
    unused: u32 = 0,
};

/// Three rows: from the resting body to the world.
pub const Bone = extern struct { x: [4]f32, y: [4]f32, z: [4]f32 };

/// How far an expression moves one point.
pub const Soft = extern struct { position: [3]f32, unused0: f32 = 0, normal: [3]f32, unused1: f32 = 0 };

/// A material as MToon 1.0 describes it. Each `_map` is the number of a picture, or -1.
pub const Toon = extern struct {
    base: [4]f32,
    shade: [3]f32,
    shift: f32,
    emissive: [3]f32,
    toony: f32,
    rim: [3]f32,
    rim_power: f32,
    matcap: [3]f32,
    rim_lift: f32,
    outline: [3]f32,
    outline_width: f32,
    rim_mix: f32,
    outline_mix: f32,
    even: f32,
    cutoff: f32,
    scroll: [3]f32,
    bump: f32,
    uv: [4]f32,
    base_map: i32,
    shade_map: i32,
    normal_map: i32,
    emissive_map: i32,
    matcap_map: i32,
    rim_map: i32,
    shift_map: i32,
    width_map: i32,
    scroll_map: i32,
    shift_scale: f32,
    mode: Mode,
    queue: i32,

    pub const Mode = packed struct(u32) {
        see: enum(u2) { solid, cut_out, clear, _ },
        both_sides: bool,
        writes_depth: bool,
        toon: bool,
        /// 0 for none, 1 as wide as the world says, 2 as wide as the screen says.
        line: u27,
    };

    pub fn clear(self: Toon) bool {
        return self.mode.see == .clear;
    }

    pub fn outlined(self: Toon) bool {
        return self.mode.line != 0 and self.outline_width > 0 and !self.clear();
    }
};
