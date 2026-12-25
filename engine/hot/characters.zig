//! What is done with every triangle of a character before it is drawn for the first time.
pub const panic = @import("hot").panic;

comptime {
    _ = @import("people").Model.init;
}
