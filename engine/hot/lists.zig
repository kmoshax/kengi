//! What makes long lists for the card or for the network: the sides of blocks and which of them are drawn, letters, puffs, what has
//! changed, and the hash of whole files.
pub const panic = @import("hot").panic;

comptime {
    _ = @import("block_shapes").Shape.make;
    _ = @import("block_choice").Choice.make;
    _ = @import("outlines").Shelf.addLetters;
    _ = @import("puffs").farthestFirst;
    _ = @import("difference").findChanged;
    _ = @import("difference").choose;
    _ = @import("difference").write;
    _ = @import("difference").read;
    _ = @import("kept").hashOf;
}
