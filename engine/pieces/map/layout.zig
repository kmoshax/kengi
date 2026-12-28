//! What the shaders of a map read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

pub const stops_rays = true;

/// A map, for its own shaders.
pub const Map = extern struct {
    vertices: At(gpu.Vertex),
    /// The first one is the map itself.
    copies: At(Copy),
    materials: At(gpu.Material),
    nodes: At(Node),
    triangles: At(Triangle),
};

/// The number of a thing of a map is that of its copy, and in so many bits below it that of its material.
pub const material_bits = 10;

/// Where something is, where its x, y and z go, and what its colours are multiplied with.
pub const Copy = extern struct { position: [3]f32, right: [3]f32, up: [3]f32, back: [3]f32, dye: [3]f32 = .{ 1, 1, 1 } };

/// Part of the tree over the map's triangles. With `count` 0 its two children are at `first` and `first + 1`.
pub const Node = extern struct { low: [3]f32, first: u32, high: [3]f32, count: u32 };

/// Rays keep the `count` of a node in so many bits.
pub const count_bits = 4;

/// A corner, the two edges from it, the material, and what its colours are multiplied with: red, green and blue in ten bits each, where
/// all bits together are `brightest_dye`.
pub const Triangle = extern struct { corner: [3]f32, material: u32, u: [3]f32, dye: u32, v: [3]f32, unused: u32 = 0 };

pub const brightest_dye = 8.0;
