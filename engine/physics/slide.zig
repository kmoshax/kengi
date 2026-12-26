const math = @import("math");
const Near = @import("near.zig").Near;
const V3 = math.V3;
const splat = math.splat;

/// This near to the ground is on it.
const ground_gap = 0.02;
/// A step must go on for this far, and not rise by more than that on the way. Otherwise it is a wall that leans.
const step_depth = 0.1;
/// No floor comes up by more than this at once. What is deeper in somebody came from the side.
const floor_rise = 0.1;

/// Whoever is no deeper in something than this comes out while they walk.
const shallow = 0.03;
/// Eight, along the ground.
const ways_out = [_]V3{
    .{ 1, 0, 0 },     .{ -1, 0, 0 },     .{ 0, 0, 1 },      .{ 0, 0, -1 },
    .{ 0.7, 0, 0.7 }, .{ -0.7, 0, 0.7 }, .{ 0.7, 0, -0.7 }, .{ -0.7, 0, -0.7 },
};

pub const Moved = extern struct {
    position: [3]f32 = @splat(0),
    velocity: [3]f32 = @splat(0),
    grounded: bool = false,
};

/// Whether an upright box touches nothing there.
pub fn hasRoom(world: anytype, position: V3, size: V3) bool {
    var near: Near = .{};
    near.find(world, position - size, position + size);
    return !near.touches(position, size);
}

/// Moves an upright box through the world. It slides along what it touches and climbs steps up to `step_up`.
pub fn slide(world: anytype, from: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Moved {
    const beside = @max(step_depth, size[0] * 0.5) + 0.05;
    const reach = @abs(velocity) * splat(dt) + size * splat(0.5) + V3{ beside, @max(step_up, floor_rise) + 0.05, beside };
    var near: Near = .{};
    near.find(world, from - reach, from + reach);

    const position = freed(&near, risen(&near, from, size, dt), size);
    const on_ground = near.touches(position - V3{ 0, ground_gap, 0 }, size);

    var flat = push(&near, position, velocity, size, dt);
    if (on_ground and velocity[1] <= 0 and !flat.grounded and step_up > 0) stayDown(&near, &flat, size, step_up, dt);

    const wanted = velocity[0] * velocity[0] + velocity[2] * velocity[2];
    const got = flat.velocity[0] * flat.velocity[0] + flat.velocity[2] * flat.velocity[2];
    const stopped = got < wanted * 0.999;
    if (!stopped or !on_ground or step_up <= 0) return flat;
    return climb(&near, position, velocity, size, step_up, dt, flat) orelse flat;
}

/// On top of a floor that has come up into the feet, like the deck of a ship. Otherwise nobody could move there.
fn risen(near: *const Near, position: V3, size: V3, dt: f32) V3 {
    if (!near.touches(position, size)) return position;

    const lifted = position + V3{ 0, floor_rise, 0 };
    if (near.touches(lifted, size)) return position;
    return push(near, lifted, .{ 0, -floor_rise / dt, 0 }, size, dt).position;
}

/// Whoever stands deep in something, because it moved or the game put them there, comes out on the nearest side. The middle stays on
/// its own side of a wall, so nobody gets through one.
fn freed(near: *const Near, position: V3, size: V3) V3 {
    if (!near.touches(position, size - splat(2 * shallow))) return position;

    var far: f32 = shallow;
    while (far < size[0] * 0.5) : (far += shallow) {
        for (ways_out) |way| {
            const beside = position + way * splat(far);
            if (!near.touches(beside, size)) return beside;
        }
    }
    return position;
}

/// Down stairs or off a kerb: stays on the ground instead of flying off every step.
fn stayDown(near: *const Near, moved: *Moved, size: V3, step_up: f32, dt: f32) void {
    const down = push(near, moved.position, .{ 0, -step_up / dt, 0 }, size, dt);
    if (!down.grounded) return;
    moved.position = down.position;
    moved.velocity[1] = 0;
    moved.grounded = true;
}

/// Up, forward, and down again. Only when that comes further than walking did.
fn climb(near: *const Near, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32, walked: Moved) ?Moved {
    const lifted = position + V3{ 0, step_up, 0 };
    if (near.touches(lifted, size)) return null;

    var high = push(near, lifted, .{ velocity[0], 0, velocity[2] }, size, dt);
    const down = push(near, high.position, .{ 0, -(step_up + ground_gap) / dt, 0 }, size, dt);
    if (!down.grounded or flatDistance(position, down.position) <= flatDistance(position, walked.position) + 1e-5) return null;

    if (isTooSteep(near, down.position, velocity, size, step_up, dt)) return null;

    high.position = down.position;
    high.grounded = true;
    return high;
}

/// Whether the ground goes on rising right after a step. Whoever comes along a wall there goes on along it.
fn isTooSteep(near: *const Near, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) bool {
    const ahead = math.normalize(V3{ velocity[0], 0, velocity[2] }) * splat(step_depth / dt);
    const above = push(near, position + V3{ 0, step_up, 0 }, ahead, size, dt).position;
    const next: V3 = push(near, above, .{ 0, -step_up / dt, 0 }, size, dt).position;
    return next[1] - position[1] > step_depth;
}

fn flatDistance(a: V3, b: V3) f32 {
    const way = b - a;
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}

/// One axis at a time, up and down last, so walking along a wall never catches on it.
fn push(near: *const Near, from: V3, speed: V3, size: V3, dt: f32) Moved {
    var moved: Moved = .{ .position = from, .velocity = speed };

    inline for (.{ 0, 2, 1 }) |axis| {
        const total = moved.velocity[axis] * dt;
        // Short moves, so nothing thin is passed through at high speed.
        const count = @max(1, @ceil(@abs(total) / @max(0.05, size[axis] * 0.5)));

        var left = count;
        while (left > 0) : (left -= 1) {
            moved.position[axis] += total / count;
            const back = near.stop(moved.position, size, axis, total / count) orelse continue;

            moved.position[axis] = back;
            moved.velocity[axis] = 0;
            if (axis == 1 and total < 0) moved.grounded = true;
            break;
        }
    }
    return moved;
}
