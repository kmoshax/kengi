//! Everything that is drawn. This folder knows what is in the shared memory, and nothing about the network.
const renderer = @import("renderer.zig");

pub const Renderer = renderer.Renderer;
/// What the GPU is timed on.
pub const parts = renderer.parts;
pub const Model = @import("model.zig").Model;
pub const c = @import("c");
