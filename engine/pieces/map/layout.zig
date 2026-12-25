//! What the shaders of a map read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// A map, for its own shaders.
pub const Map = extern struct {
    vertices: At(gpu.Vertex),
    materials: At(gpu.Material),
    nodes: At(Node),
    triangles: At(Triangle),
};

/// Part of the tree over the map's triangles. With `count` 0 its two children are at `first` and `first + 1`.
pub const Node = extern struct { low: [3]f32, first: u32, high: [3]f32, count: u32 };

/// A corner, the two edges from it, and the material.
pub const Triangle = extern struct { corner: [3]f32, material: u32, u: [3]f32, unused0: u32 = 0, v: [3]f32, unused1: u32 = 0 };
