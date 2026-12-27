//! One tick of a vehicle among everything that stands around it.
const engine = @import("engine");
const physics = @import("physics");
const vehicle = physics.vehicle;

/// In quick.zig, beside the libraries.
extern fn kengi_drive(
    near: *const physics.Near,
    make: *const physics.Make,
    state: *vehicle.State,
    wish: *const vehicle.Wish,
    others: [*]physics.Heavy,
    other_count: usize,
    seconds: f32,
    jolt: *vehicle.Jolt,
) void;

var near: physics.Near = .{};

/// `others` is what it may push. How much faster that goes stands in there afterwards.
pub fn step(make: *const physics.Make, state: *vehicle.State, wish: vehicle.Wish, others: []physics.Heavy, seconds: f32) vehicle.Jolt {
    const bounds = vehicle.boundsOf(make, state.position, state.velocity, seconds);
    near.find(engine.withoutEntities(), bounds.low, bounds.high);
    var jolt: vehicle.Jolt = .{};
    kengi_drive(&near, make, state, &wish, others.ptr, others.len, seconds, &jolt);
    return jolt;
}
