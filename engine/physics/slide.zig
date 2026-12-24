const std = @import("std");
const math = @import("math");
const pack = @import("scene");
const physics = @import("physics.zig");
const Block = physics.Block;
const V3 = math.V3;
const splat = math.splat;

/// This near to the ground is on it.
const ground_gap = 0.02;

pub const Moved = extern struct {
    position: [3]f32 = @splat(0),
    velocity: [3]f32 = @splat(0),
    grounded: bool = false,
};

/// Moves an upright box through the level. It slides along what it touches and climbs steps up to `step_up`.
pub fn slide(boxes: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Moved {
    const near: Near = .around(boxes, position, velocity, size, step_up, dt);
    const on_ground = near.touches(position - V3{ 0, ground_gap, 0 }, size);

    var flat = near.push(position, velocity, size, dt);
    if (on_ground and velocity[1] <= 0 and !flat.grounded and step_up > 0) stayDown(near, &flat, size, step_up, dt);

    const wanted = velocity[0] * velocity[0] + velocity[2] * velocity[2];
    const got = flat.velocity[0] * flat.velocity[0] + flat.velocity[2] * flat.velocity[2];
    const stopped = got < wanted * 0.999;
    if (!stopped or !on_ground or step_up <= 0) return flat;
    return climb(near, position, velocity, size, step_up, dt, flat) orelse flat;
}

/// Down stairs or off a kerb: stays on the ground instead of flying off every step.
fn stayDown(near: Near, moved: *Moved, size: V3, step_up: f32, dt: f32) void {
    const down = near.push(moved.position, .{ 0, -step_up / dt, 0 }, size, dt);
    if (!down.grounded) return;
    moved.position = down.position;
    moved.velocity[1] = 0;
    moved.grounded = true;
}

/// Up, forward, and down again. Only when that comes further than walking did.
fn climb(near: Near, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32, walked: Moved) ?Moved {
    const lifted = position + V3{ 0, step_up, 0 };
    if (near.touches(lifted, size)) return null;

    var high = near.push(lifted, .{ velocity[0], 0, velocity[2] }, size, dt);
    const down = near.push(high.position, .{ 0, -(step_up + ground_gap) / dt, 0 }, size, dt);
    if (!down.grounded or flatDistance(position, down.position) <= flatDistance(position, walked.position) + 1e-5) return null;

    high.position = down.position;
    high.grounded = true;
    return high;
}

fn flatDistance(a: V3, b: V3) f32 {
    const way = b - a;
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}

/// What is near a moving box, picked once per move.
const Near = struct {
    boxes: []const Block,
    cubes: [128]Block = undefined,
    cube_count: usize = 0,
    solids: [96]u16 = undefined,
    solid_count: usize = 0,

    fn around(level: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Near {
        const has_map = physics.map.solids.len > 0;
        const reach = @abs(velocity) * splat(dt) + size * splat(0.5) + V3{ 0.05, step_up + 0.05, 0.05 };

        var near: Near = .{ .boxes = if (has_map) &.{} else level };
        near.pickSolids(position - reach, position + reach);
        if (physics.cells.size[0] > 0) near.pickCubes(position - reach, position + reach);
        return near;
    }

    fn pickSolids(self: *Near, low: V3, high: V3) void {
        for (physics.map.solids, 0..) |solid, i| {
            if (@reduce(.Or, @as(V3, solid.low) > high) or @reduce(.Or, @as(V3, solid.high) < low)) continue;
            if (self.solid_count == self.solids.len) return;
            self.solids[self.solid_count] = @intCast(i);
            self.solid_count += 1;
        }
    }

    fn pickCubes(self: *Near, low: V3, high: V3) void {
        const first = physics.cells.place(low);
        const last = physics.cells.place(high);

        var x = first[0];
        while (x <= last[0]) : (x += 1) {
            var z = first[2];
            while (z <= last[2]) : (z += 1) {
                var y = first[1];
                while (y <= last[1]) : (y += 1) self.pickCube(.{ x, y, z });
            }
        }
    }

    fn pickCube(self: *Near, at: [3]i32) void {
        if (self.cube_count == self.cubes.len or !physics.cells.wall(at[0], at[1], at[2])) return;
        self.cubes[self.cube_count] = .{ .center = physics.cells.middle(at), .size = .{ 1, 1, 1 }, .color = @splat(0) };
        self.cube_count += 1;
    }

    fn touches(self: *const Near, position: V3, size: V3) bool {
        for (self.boxes) |box| if (overlaps(box, position, size)) return true;
        for (self.cubes[0..self.cube_count]) |cube| if (overlaps(cube, position, size)) return true;
        for (self.solids[0..self.solid_count]) |i| {
            if (wayOut(physics.map.solids[i], position, size, 1, 1) != null) return true;
        }
        return false;
    }

    /// One axis at a time, up and down last, so walking along a wall never catches on it.
    fn push(self: *const Near, from: V3, speed: V3, size: V3, dt: f32) Moved {
        var moved: Moved = .{ .position = from, .velocity = speed };

        inline for (.{ 0, 2, 1 }) |axis| {
            const total = moved.velocity[axis] * dt;
            // Short moves, so nothing thin is passed through at high speed.
            const count = @max(1, @ceil(@abs(total) / @max(0.05, size[axis] * 0.5)));

            var left = count;
            while (left > 0) : (left -= 1) {
                moved.position[axis] += total / count;
                const back = self.stop(moved.position, size, axis, total / count) orelse continue;

                moved.position[axis] = back;
                moved.velocity[axis] = 0;
                if (axis == 1 and total < 0) moved.grounded = true;
                break;
            }
        }
        return moved;
    }

    /// Where along `axis` something in the way leaves a box that has just moved there by `step`, or null when the way is free.
    fn stop(self: *const Near, moved_to: V3, size: V3, axis: usize, step: f32) ?f32 {
        const back: f32 = if (step > 0) -1 else 1;
        var position: [3]f32 = moved_to;
        var stopped = false;

        for (self.solids[0..self.solid_count]) |i| {
            const out = wayOut(physics.map.solids[i], position, size, axis, back) orelse continue;
            // Never thrown further than this step went: anything more was already stuck before it.
            position[axis] += back * @min(out, @abs(step) + 0.02);
            stopped = true;
        }

        inline for (.{ self.boxes, self.cubes[0..self.cube_count] }) |list| for (list) |box| {
            if (!overlaps(box, position, size)) continue;
            const reach = (box.size[axis] + @as([3]f32, size)[axis]) * 0.5;
            position[axis] = box.center[axis] + back * reach;
            stopped = true;
        };
        return if (stopped) position[axis] else null;
    }
};

fn overlaps(box: Block, position: V3, size: V3) bool {
    const reach = (@as(V3, box.size) + size) * splat(0.5) - splat(1e-4);
    return @reduce(.And, @abs(position - @as(V3, box.center)) < reach);
}

/// How far a box must go along `axis` to leave a solid, or null when they do not touch. `direction` is 1 or -1.
fn wayOut(solid: pack.Solid, position: V3, size: V3, axis: usize, direction: f32) ?f32 {
    const half = size * splat(0.5);
    if (@reduce(.Or, position + half <= @as(V3, solid.low)) or @reduce(.Or, position - half >= @as(V3, solid.high))) return null;

    var nearest = std.math.inf(f32);
    for (physics.planesOf(solid)) |plane| {
        const normal: V3 = plane.normal;
        const inside = plane.far + math.dot(@abs(normal), half) - math.dot(normal, position);
        if (inside <= 1e-4) return null;

        const along = plane.normal[axis] * direction;
        if (along > 1e-3) nearest = @min(nearest, inside / along);
    }
    return nearest;
}
