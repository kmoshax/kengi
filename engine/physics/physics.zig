//! What stops movement and rays: the level's boxes, the solid shapes of a map file, and a world of blocks.
const std = @import("std");
const math = @import("math");
const pack = @import("scene");
const Cells = @import("blocks").Cells;
const V3 = math.V3;
const splat = math.splat;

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

/// What is near a moving box, picked once per move.
const Near = struct {
    boxes: []const Block,
    cubes: [128]Block = undefined,
    cube_count: usize = 0,
    solids: [96]u16 = undefined,
    count: usize = 0,

    fn around(level: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Near {
        var n: Near = .{ .boxes = if (map.solids.len > 0) &.{} else level };
        const way = @abs(velocity) * splat(dt) + size * splat(0.5) + V3{ 0.05, step_up + 0.05, 0.05 };
        for (map.solids, 0..) |s, i| {
            if (@reduce(.Or, @as(V3, s.low) > position + way) or @reduce(.Or, @as(V3, s.high) < position - way)) continue;
            if (n.count == n.solids.len) break;
            n.solids[n.count] = @intCast(i);
            n.count += 1;
        }
        if (cells.size[0] > 0) {
            const low = cells.place(position - way);
            const high = cells.place(position + way);
            var x = low[0];
            while (x <= high[0]) : (x += 1) {
                var z = low[2];
                while (z <= high[2]) : (z += 1) {
                    var y = low[1];
                    while (y <= high[1]) : (y += 1) if (cells.wall(x, y, z) and n.cube_count < n.cubes.len) {
                        n.cubes[n.cube_count] = .{ .center = cells.middle(.{ x, y, z }), .size = .{ 1, 1, 1 }, .color = @splat(0) };
                        n.cube_count += 1;
                    };
                }
            }
        }
        return n;
    }
};
/// How far a box must go back along `axis` to leave a solid, or null when they do not touch. `back` is 1 or -1.
fn leaves(s: pack.Solid, position: V3, size: V3, axis: usize, back: f32) ?f32 {
    const half = size * splat(0.5);
    if (@reduce(.Or, position + half <= @as(V3, s.low)) or @reduce(.Or, position - half >= @as(V3, s.high))) return null;
    var best = std.math.inf(f32);
    for (map.planes[s.first..][0..s.planes.count]) |f| {
        const n: V3 = f.normal;
        const inside = f.far + math.dot(@abs(n), half) - math.dot(n, position);
        if (inside <= 1e-4) return null;
        const along = @as([3]f32, f.normal)[axis] * back;
        if (along > 1e-3) best = @min(best, inside / along);
    }
    return best;
}

pub const Moved = extern struct {
    position: [3]f32 = @splat(0),
    velocity: [3]f32 = @splat(0),
    grounded: bool = false,
};

/// Moves an upright box through the level. It slides along what it touches and climbs steps up to `step_up`.
pub fn slide(boxes: []const Block, position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) Moved {
    const level = Near.around(boxes, position, velocity, size, step_up, dt);
    const standing = velocity[1] <= 0 and touches(level, position - V3{ 0, 0.02, 0 }, size);
    var flat = push(level, position, velocity, size, dt);
    if (standing and !flat.grounded and step_up > 0) {
        // Walking down stairs or off a kerb: stay on the ground instead of flying off every step.
        const down = push(level, flat.position, V3{ 0, -step_up / dt, 0 }, size, dt);
        if (down.grounded) {
            flat.position = down.position;
            flat.velocity[1] = 0;
            flat.grounded = true;
        }
    }
    // Only try to climb when walking into something, never in the air.
    const wanted = velocity[0] * velocity[0] + velocity[2] * velocity[2];
    const got = flat.velocity[0] * flat.velocity[0] + flat.velocity[2] * flat.velocity[2];
    if (step_up <= 0 or got >= wanted * 0.999 or !touches(level, position - V3{ 0, 0.02, 0 }, size)) return flat;
    const lift = V3{ 0, step_up, 0 };
    if (touches(level, position + lift, size)) return flat;
    var high = push(level, position + lift, V3{ velocity[0], 0, velocity[2] }, size, dt);
    const down = push(level, high.position, V3{ 0, -(step_up + 0.02) / dt, 0 }, size, dt);
    const flat_far = far(position, flat.position);
    if (!down.grounded or far(position, down.position) <= flat_far + 1e-5) return flat;
    high.position = down.position;
    high.grounded = true;
    flat = high;
    return flat;
}
fn far(a: V3, b: V3) f32 {
    const d = b - a;
    return @sqrt(d[0] * d[0] + d[2] * d[2]);
}
fn overlaps(b: Block, position: V3, size: V3) bool {
    const reach = (@as(V3, b.size) + size) * splat(0.5) - splat(1e-4);
    const d = @abs(position - @as(V3, b.center));
    return d[0] < reach[0] and d[1] < reach[1] and d[2] < reach[2];
}
fn touches(level: Near, position: V3, size: V3) bool {
    for (level.boxes) |b| if (overlaps(b, position, size)) return true;
    for (level.cubes[0..level.cube_count]) |b| if (overlaps(b, position, size)) return true;
    for (level.solids[0..level.count]) |i| if (leaves(map.solids[i], position, size, 1, 1) != null) return true;
    return false;
}
/// One axis at a time, up and down last, so walking along a wall never catches on it.
fn push(level: Near, from: V3, speed: V3, size: V3, dt: f32) Moved {
    var p = from;
    var v = speed;
    var grounded = false;
    inline for (.{ 0, 2, 1 }) |axis| {
        // Short moves, so nothing thin is passed through at high speed.
        const total = v[axis] * dt;
        const pieces = @max(1, @ceil(@abs(total) / @max(0.05, size[axis] * 0.5)));
        var left = pieces;
        while (left > 0) : (left -= 1) {
            p[axis] += total / pieces;
            for (level.solids[0..level.count]) |i| {
                const back: f32 = if (total > 0) -1 else 1;
                const out = leaves(map.solids[i], p, size, axis, back) orelse continue;
                // Never thrown further than this step went: anything more was already stuck before it.
                p[axis] += back * @min(out, @abs(total / pieces) + 0.02);
                if (axis == 1 and total < 0) grounded = true;
                v[axis] = 0;
                left = 1;
            }
            inline for (.{ level.boxes, level.cubes[0..level.cube_count] }) |list| for (list) |b| {
                if (!overlaps(b, p, size)) continue;
                const reach = (b.size[axis] + size[axis]) * 0.5;
                p[axis] = if (total > 0) b.center[axis] - reach else b.center[axis] + reach;
                if (axis == 1 and total < 0) grounded = true;
                v[axis] = 0;
                left = 1;
            };
        }
    }
    return .{ .position = p, .velocity = v, .grounded = grounded };
}

/// Distance along a ray to an upright box, or null when it misses. `direction` must have length 1.
pub fn rayBox(from: V3, direction: V3, center: V3, size: V3) ?f32 {
    const half = size * splat(0.5);
    var near: f32 = 0;
    var leave: f32 = std.math.inf(f32);
    inline for (0..3) |i| {
        const o = from[i] - center[i];
        if (@abs(direction[i]) < 1e-8) {
            if (@abs(o) > half[i]) return null;
        } else {
            const a = (-half[i] - o) / direction[i];
            const b = (half[i] - o) / direction[i];
            near = @max(near, @min(a, b));
            leave = @min(leave, @max(a, b));
        }
    }
    return if (near <= leave) near else null;
}
fn raySolid(s: pack.Solid, from: V3, direction: V3) ?f32 {
    var near: f32 = 0;
    var leave: f32 = std.math.inf(f32);
    for (map.planes[s.first..][0..s.planes.count]) |f| {
        const out = math.dot(@as(V3, f.normal), from) - f.far;
        const speed = math.dot(@as(V3, f.normal), direction);
        if (@abs(speed) < 1e-8) {
            if (out > 0) return null;
        } else if (speed < 0) near = @max(near, -out / speed) else leave = @min(leave, -out / speed);
    }
    return if (near <= leave) near else null;
}
/// Distance to the first wall, or `reach` when nothing is in the way.
pub fn rayLevel(level: []const Block, from: V3, direction: V3, reach: f32) f32 {
    var best = reach;
    if (cells.size[0] > 0) if (cells.ray(from, direction, reach)) |hit| {
        best = @min(best, hit.far);
    };
    if (map.solids.len == 0) for (level) |b| if (rayBox(from, direction, b.center, b.size)) |d| {
        best = @min(best, d);
    };
    for (map.solids) |s| if (!s.planes.lets_rays_through) {
        const low: V3 = s.low;
        const high: V3 = s.high;
        const at = rayBox(from, direction, (low + high) * splat(0.5), high - low) orelse continue;
        if (at < best) best = @min(best, raySolid(s, from, direction) orelse continue);
    };
    return best;
}
