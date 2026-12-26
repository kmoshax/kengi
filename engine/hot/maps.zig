//! What is worked out about a whole map before it is drawn for the first time.
pub const panic = @import("hot").panic;

comptime {
    _ = @import("map_cutting").thin;
    _ = @import("map_cutting").cut;
}
