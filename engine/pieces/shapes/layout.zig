//! What the shaders of shapes read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

/// They throw shadows through the shadow map, and other light passes through them.
pub const stops_rays = false;

pub const Shapes = extern struct {
    /// Of all files, one after the other.
    vertices: At(gpu.Vertex),
    materials: At(gpu.Material),
    /// Those in this picture. The number of a thing says with its first bits which of them it belongs to, and with its last
    /// `material_bits` bits its material.
    placed: At(Placed),
    /// Those that never move. In the numbers of things they come after `max_shown` others.
    still: At(Placed),
};

pub const material_bits = 16;
/// The most that are drawn in one picture, and the most that stand still.
pub const max_shown = 4096;
pub const max_still = 1 << 15;

pub const Placed = extern struct {
    now: Pose,
    /// Where it was in the last picture.
    before: Pose,
    is_in_front: u32,
    /// What its colour is multiplied with, where the corners take that.
    dye: [3]f32,
};

pub const Pose = extern struct {
    at: [3]f32,
    unused: u32 = 0,
    /// A turn as x, y, z, w.
    turned: [4]f32,
};
