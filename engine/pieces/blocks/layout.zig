//! What the shaders of blocks read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// A world of blocks, for its own shaders.
pub const Land = extern struct {
    /// The kind of every block, four in each number.
    cells: At(u32),
    kinds: At(Kind),
    faces: At(Face),
    /// In blocks.
    size: [3]i32,
    unused: u32 = 0,
};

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

/// One side of one block.
pub const Face = extern struct {
    /// x, y and z of the block, 8 bits each, then which side.
    place: u32,
    /// The kind, then how open each corner is with 2 bits each, then which edges are round.
    look: u32,

    /// Instead of one of the six sides: a large piece of the water around the world.
    pub const sea = 7;
};
