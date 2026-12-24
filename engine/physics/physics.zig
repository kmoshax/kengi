//! What stops movement and rays: the level's boxes, the solid shapes of a map file, and a world of blocks.
const pack = @import("scene");
const Cells = @import("blocks").Cells;

pub const Moved = @import("slide.zig").Moved;
pub const slide = @import("slide.zig").slide;
pub const rayBox = @import("rays.zig").rayBox;
pub const rayLevel = @import("rays.zig").rayLevel;

/// A box of the level.
pub const Block = extern struct {
    center: [3]f32,
    size: [3]f32,
    color: [3]f32,
};

/// The world of blocks, if there is one.
pub var cells: Cells = .{};
/// The map file in use. When there is one, it takes the place of the boxes in the scene.
pub var map: struct { solids: []const pack.Solid = &.{}, planes: []const pack.Plane = &.{} } = .{};

pub fn planesOf(solid: pack.Solid) []const pack.Plane {
    return map.planes[solid.first..][0..solid.planes.count];
}
