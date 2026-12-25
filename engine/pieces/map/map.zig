//! A map from a file: what stands still, and is made of triangles.
pub const layout = @import("layout.zig");

/// A game says nothing about its map. What it can bump into comes from the file.
pub const Share = extern struct {
    pub fn clear(_: *Share) void {}
};
