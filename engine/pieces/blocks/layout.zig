//! What the shaders of blocks read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// A world of blocks, for its own shaders.
pub const Land = extern struct {
    kinds: At(Kind),
    /// Faces and columns of all parts lie in the same memory.
    faces: At(Face),
    columns: At(u32),
    parts: At(Part),
    /// Which part is drawn where: a square of `places_wide` by `places_wide` numbers for each level, which goes on at its other side.
    places: At(u32),
    /// Water of parts is drawn in a square around the eye, and the sea outside of it. Where that is, how large, and how high the
    /// world is.
    middle: [2]f32,
    size: [3]i32,
    level_count: u32,
};

pub const places_wide = 32;
/// In `Land.places`: nothing is drawn there by this level or a finer one, or something finer is.
pub const no_part = 0xffff_ffff;
pub const finer_parts = 0xffff_fffe;

/// Some of the land, as wide as 32 of its columns.
pub const Part = extern struct {
    /// Its lowest x and z.
    corner: [2]i32,
    level: u32,
    /// Everything above is air.
    top: u32,
    /// Where its columns begin in `Land.columns`: for each one where its runs begin and how high it is, see `column_start_bits`,
    /// and then the runs, two in each number.
    columns: u32,
    /// How much of it is there while it takes the place of others, from 0 to 1.
    amount: f32,
    unused: [2]u32 = @splat(0),
};

/// The lower bits say where the runs of a column begin. What is above them is how many blocks high it is.
pub const column_start_bits = 20;

/// How one kind of block looks. Kind 0 is air and has no entry in the game's list.
pub const Kind = extern struct {
    color: [3]f32,
    glow: f32,
    surface: gpu.Surface,
    unused: [3]u32 = @splat(0),

    /// Light and eyes go through.
    pub fn clear(self: Kind) bool {
        return self.surface == .glass or self.surface == .water;
    }

    pub fn solid(self: Kind) bool {
        return self.surface != .water;
    }
};

/// One side of one block, or of many beside each other that look the same.
pub const Face = extern struct {
    place: Place,
    look: Look,

    pub const Place = packed struct(u32) {
        /// Which column of the part, and which block above the floor.
        x: u8,
        y: u8,
        z: u8,
        side: u3,
        /// How many columns wide it is, without the first.
        more_wide: u5,
    };

    pub const Look = packed struct(u32) {
        kind: u8,
        /// How open each corner is, with 2 bits each.
        corners: u8,
        /// Which edges stick out.
        round: u4,
        /// How many blocks high it is without the first, or how many columns deep when it is flat.
        more_high: u8,
        /// The top of water, which is a little lower than a block.
        is_low: bool = false,
        unused: u3 = 0,
    };

    /// Instead of one of the six sides: a large piece of the water around the land.
    pub const sea = 7;
};
