//! Plants on the hills: grass, herbs, bushes and trees. A game describes them, and says what grows in every square of 4 metres.
const math = @import("math");
const physics = @import("physics");
const V3 = math.V3;

pub const layout = @import("layout.zig");

/// Along each side of the largest world.
pub const most_squares = 2048;

pub const Square = extern struct {
    /// The number of the kind of tree. 0 is none.
    tree: u8 = 0,
    size: u8 = 0,
    /// The number of the sward, and how thick it is. Without any thickness nothing grows.
    sward: u8 = 0,
    thick: u8 = 0,
};

/// What a game says about its plants, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Squares along each side. Zero when nothing grows.
    side: u32,
    /// Goes up when they were made again.
    version: u32,
    /// Blades on a square metre.
    dense: f32,
    herbs: [layout.most_herbs]layout.Herb,
    swards: [layout.most_swards]layout.Sward,
    squares: [most_squares * most_squares]Square,

    /// Plants stay from one picture to the next.
    pub fn clear(_: *Share) void {}
};

/// What stops whoever walks: only the wood.
pub const Trunks = struct {
    pub fn near(_: Trunks, _: V3, _: V3, _: *physics.Near) void {}

    pub fn distance(_: Trunks, _: V3, _: V3, _: f32) ?f32 {
        return null;
    }
};
