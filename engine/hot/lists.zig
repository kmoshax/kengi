//! What makes long lists for the card or for the network: the sides of blocks, letters, puffs, and what has changed.
pub const panic = @import("hot").panic;

comptime {
    _ = @import("block_shapes").Shape.make;
    _ = @import("outlines").Shelf.addLetters;
    _ = @import("puffs").farthestFirst;
    _ = @import("difference").difference;
}
