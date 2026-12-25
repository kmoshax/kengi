//! What the shaders of shapes read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

pub const Shapes = extern struct {
    /// Of all files, one after the other.
    vertices: At(gpu.Vertex),
    materials: At(gpu.Material),
    /// Those in this picture. The number of an instance is a place in this list.
    placed: At(Placed),
};

/// Where a shape is, and where it was in the last picture.
pub const Placed = extern struct { now: Pose, before: Pose };

pub const Pose = extern struct {
    at: [3]f32,
    unused: u32 = 0,
    /// A turn as x, y, z, w.
    turned: [4]f32,
};
