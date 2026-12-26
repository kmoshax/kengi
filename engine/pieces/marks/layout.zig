//! What the shaders of marks read. It becomes Slang while building, as shaders/layout.zig does.
const At = @import("shaders").At;

/// They are as thin as paint.
pub const stops_rays = false;

pub const Marks = extern struct { left: At(Mark) };

/// `away` points out of what it lies on.
pub const Mark = extern struct {
    at: [3]f32,
    width: f32,
    away: [3]f32,
    /// Which shader of the game says what it looks like.
    look: u32,
    color: [3]f32,
    unused: u32 = 0,
};
