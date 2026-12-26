//! What the shaders of hills read. It becomes Slang while building, as shaders/layout.zig does.
const gpu = @import("shaders");
const At = gpu.At;

pub const stops_rays = true;

/// Hills, for their own shaders. How high they are is in `Frame.heights`.
pub const Hills = extern struct {
    /// How much of each soil but the first lies at every point, with 8 bits each.
    covers: At(u32),
    soils: At(gpu.Material),
    /// The highest ground of every tile.
    tops: At(f32),
};

/// Soils in one world. The first one is wherever no other is.
pub const most_soils = 5;

/// Points along each side of a tile.
pub const tile_points = 8;

/// The ground is drawn in square patches. Those far away are larger, and have as many cells. The smallest cells are this wide.
pub const smallest_cell = 1;

/// How far away a patch may be, compared with how wide it is. With less, neighbours would not fit together.
pub const reach_of_width = 6;

/// Cells along each side of a patch.
pub const patch_cells = 32;

/// One of them. It is the number of its thing.
pub const Patch = extern struct {
    place: Place,

    /// How much larger than the smallest it is, as a power of two, and where it is among those of that size.
    pub const Place = packed struct(u32) { level: u4, x: u14, z: u14 };
};
