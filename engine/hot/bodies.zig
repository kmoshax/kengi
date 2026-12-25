//! What works through every joint of everybody in every picture, and what rays run into.
const people = @import("people");
const Shared = @import("bridge").Shared;

pub const panic = @import("hot").panic;

comptime {
    _ = @import("moving").move;
    _ = people.Body.writeJoints;
    _ = Shared.ray;
    _ = Shared.rayToWhatStays;
    _ = Shared.hitWhatStays;
}
