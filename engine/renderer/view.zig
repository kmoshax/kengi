//! Where the eye is and what light there is: everything about one picture that the shaders need to know.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const Camera = @import("bridge").Camera;
const V3 = math.V3;
const splat = math.splat;

/// The most light probes a grid may have.
pub const max_probes = 32768;

/// Where the light probes stand: an even grid over the whole level.
pub const Grid = struct {
    count: [3]i32 = .{ 1, 1, 1 },
    spacing: f32 = 1,
    corner: V3 = @splat(0),
    level: u64 = 0,

    pub fn over(level: []const gpu.Box, number: u64) Grid {
        if (level.len == 0) return .{ .level = number };
        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        for (level) |b| {
            const half = @as(V3, b.size) * splat(0.5);
            low = @min(low, @as(V3, b.center) - half);
            high = @max(high, @as(V3, b.center) + half);
        }
        // Room for people on top of the highest thing.
        high[1] += 2;
        return between(low, high, number);
    }

    /// Between two corners, as fine as the number of probes allows.
    pub fn between(low: V3, high: V3, number: u64) Grid {
        var g: Grid = .{ .level = number };
        while (true) : (g.spacing *= 1.15) {
            const n: @Vector(3, i32) = @intFromFloat(@ceil((high - low) / splat(g.spacing)));
            g.count = @max(n, @as(@Vector(3, i32), @splat(1)));
            if (@as(i64, g.count[0]) * g.count[1] * g.count[2] <= max_probes) break;
        }
        const n: V3 = @floatFromInt(@as(@Vector(3, i32), g.count));
        g.corner = (low + high) * splat(0.5) - (n - splat(1)) * splat(0.5 * g.spacing);
        return g;
    }

    /// In a world of blocks the probes stand around the eye, between the blocks.
    pub fn forBlocks(corner: V3, strong: bool) Grid {
        const between_blocks = corner + splat(0.75);
        if (!strong) return .{ .level = 2, .spacing = 3.2, .count = .{ 22, 12, 22 }, .corner = between_blocks };
        return .{ .level = 2, .spacing = 2.5, .count = .{ 36, 18, 36 }, .corner = between_blocks };
    }

    /// The first probe in each direction, for an eye that moves through a world of this size. Moves in whole steps.
    pub fn around(self: Grid, eye: V3, size: [3]i32) [3]i32 {
        const at: [3]f32 = (eye - self.corner) / splat(self.spacing);
        var first: [3]i32 = undefined;
        for (&first, at, self.count, 0..) |*f, x, count, i| {
            f.* = @as(i32, @intFromFloat(@floor(std.math.clamp(x, -1e6, 1e6)))) - @divTrunc(count, 2);
            if (i == 1) f.* = std.math.clamp(f.*, 0, @max(0, @divTrunc(size[1], 2) - count));
        }
        return first;
    }

    pub fn total(self: Grid) u32 {
        return @intCast(self.count[0] * self.count[1] * self.count[2]);
    }
};

/// What a list of things to draw is chosen for: the eye, or the shadow map.
pub const View = struct {
    frame: *const gpu.Frame,
    shadow: bool,

    /// How far a ball is from the eye, or null when it cannot be seen.
    pub fn sees(self: View, middle: V3, radius: f32) ?f32 {
        const f = self.frame;
        const d = middle - @as(V3, f.eye);
        const far = math.length(d);
        // Shadows come from up to this far away, along the light.
        if (self.shadow) return if (far < radius + 75) far else null;
        const z = math.dot(d, f.forward);
        if (z < -radius) return null;
        if (@abs(math.dot(d, f.right)) > z * f.tan_x + radius * @sqrt(1 + f.tan_x * f.tan_x)) return null;
        if (@abs(math.dot(d, f.up)) > z * f.tan_y + radius * @sqrt(1 + f.tan_y * f.tan_y)) return null;
        return far;
    }
};

/// What the eye sees and the light at this time of day. The rest is filled in by renderer.zig.
pub fn look(camera: Camera, wide: f32, sky: [3]f32, shadow_size: u32, time: f32) gpu.Frame {
    const forward = math.aim(camera.yaw, camera.pitch);
    const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
    const up = math.cross(right, forward);
    const eye: V3 = camera.position;
    const tan_y = @tan(camera.view * 0.5);
    const tan_x = tan_y * wide;
    // Depth is 1 at the near plane and falls toward 0 far away, which keeps precision where it is needed.
    const near = 0.05;
    const view = rows(.{ right / splat(tan_x), up / splat(-tan_y), splat(0), forward }, .{ 0, 0, near, 0 }, eye);

    // At night the light comes from the moon, opposite the sun. Near the horizon both are too weak to matter.
    const real = if (sky[1] > 8) math.normalize(V3{ 0.55, 0.62, 0.40 }) else math.aim(sky[0], sky[1]);
    const day = real[1];
    var sun = if (day >= 0) real else -real;
    // A light from the very side would need an endless shadow map.
    sun = math.normalize(V3{ sun[0], @max(sun[1], 0.12), sun[2] });
    const air = splat(1 / (@max(day, 0) + 0.04));
    const shining = if (day >= 0)
        @exp(-V3{ 0.06, 0.14, 0.30 } * air) * splat(5.4 * std.math.clamp(day / 0.05, 0, 1))
    else
        V3{ 0.10, 0.14, 0.24 } * splat(std.math.clamp((-day - 0.05) / 0.2, 0, 1));
    const side = math.normalize(math.cross(sun, .{ 0, 1, 0 }));
    const top = math.cross(side, sun);
    // The shadow map follows the player in whole texels, so shadow edges do not shimmer.
    const reach = 34;
    const size: f32 = @floatFromInt(shadow_size);
    const texel = 2.0 * @as(f32, reach) / size;
    const middle = side * splat(@round(math.dot(eye, side) / texel) * texel) + top * splat(@round(math.dot(eye, top) / texel) * texel);
    const depth = 100;
    const sun_view = rows(.{ side / splat(reach), top / splat(reach), sun / splat(-depth), splat(0) }, .{ 0, 0, 0.5, 1 }, middle);
    return .{
        .view = view,
        .sun = sun_view,
        .eye = eye,
        .time = time,
        .sun_direction = sun,
        .day = day,
        .sun_light = shining,
        .dust = sky[2],
        .haze = 0.0015 + 0.0045 * sky[2],
        .right = right,
        .tan_x = tan_x,
        .up = up,
        .tan_y = tan_y,
        .forward = forward,
        .shadow_texel = 1.0 / size,
    };
}

/// A matrix from four rows and what is added to each, applied to positions relative to `origin`.
fn rows(r: [4]V3, add: [4]f32, origin: V3) [16]f32 {
    var m: [16]f32 = undefined;
    for (0..4) |i| {
        const row: [3]f32 = r[i];
        for (0..3) |k| m[k * 4 + i] = row[k];
        m[12 + i] = add[i] - math.dot(r[i], origin);
    }
    return m;
}
