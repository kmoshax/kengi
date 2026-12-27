//! What is worked out about a whole map, and about all that grows there, before it is drawn for the first time.
pub const panic = @import("hot").panic;

comptime {
    _ = @import("map_cutting").thin;
    _ = @import("map_cutting").cut;
    _ = @import("map_cutting").Shown.choose;
    _ = @import("scene").solids.arrange;
    _ = @import("plants").grow;
}
