//! Where the eye is and what light there is.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const Camera = @import("bridge").Camera;
const V3 = math.V3;
const splat = math.splat;

/// Metres from the eye to the edge of the shadow map, and how deep the map is.
const shadow_reach = 34;
const shadow_depth = 100;

/// Decides what to draw, for the eye or for the shadow map.
pub const View = struct {
    frame: *const shaders.Frame,
    shadow: bool,

    /// How far a ball is from the eye, or null when it cannot be seen.
    pub fn sees(self: View, middle: V3, radius: f32) ?f32 {
        const frame = self.frame;
        const way = middle - @as(V3, frame.eye);
        const distance = math.length(way);
        // Shadows come from up to this far away, along the light.
        if (self.shadow) return if (distance < radius + 75) distance else null;

        const ahead = math.dot(way, frame.forward);
        const aside = @abs(math.dot(way, frame.right));
        const above = @abs(math.dot(way, frame.up));
        const is_seen = ahead >= -radius and
            aside <= ahead * frame.tan_x + radius * @sqrt(1 + frame.tan_x * frame.tan_x) and
            above <= ahead * frame.tan_y + radius * @sqrt(1 + frame.tan_y * frame.tan_y);
        return if (is_seen) distance else null;
    }
};

/// The start of what the shaders need to know. The rest is filled in by whoever has it.
pub fn look(camera: Camera, shape: f32, sky: [3]f32, shadow_size: u32, time: f32) shaders.Frame {
    const eye: V3 = camera.position;
    const forward = math.aim(camera.yaw, camera.pitch);
    const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
    const up = math.cross(right, forward);
    const tan_y = @tan(camera.view * 0.5);
    const tan_x = tan_y * shape;
    // Depth is 1 at the near plane and falls toward 0 far away, which keeps precision where it is needed.
    const near = 0.05;

    const sun_yaw, const sun_height, const dust = sky;
    const light: Light = .at(sun_yaw, sun_height);
    return .{
        .view = matrix(.{ right / splat(tan_x), up / splat(-tan_y), splat(0), forward }, .{ 0, 0, near, 0 }, eye),
        .sun = shadowMatrix(light.direction, eye, shadow_size),
        .eye = eye,
        .time = time,
        .sun_direction = light.direction,
        .day = light.day,
        .sun_light = light.color,
        .dust = dust,
        .haze = 0.0015 + 0.0045 * dust,
        .right = right,
        .tan_x = tan_x,
        .up = up,
        .tan_y = tan_y,
        .forward = forward,
        .shadow_texel = 1 / @as(f32, @floatFromInt(shadow_size)),
    };
}

/// At night the light comes from the moon, opposite the sun. Near the horizon both are too weak to matter.
const Light = struct {
    direction: V3,
    color: V3,
    /// How high the sun is, from -1 to 1.
    day: f32,

    fn at(yaw: f32, height: f32) Light {
        const nobody_chose = height > 8;
        const sun = if (nobody_chose) math.normalize(V3{ 0.55, 0.62, 0.40 }) else math.aim(yaw, height);
        const day = sun[1];
        const toward = if (day >= 0) sun else -sun;
        return .{
            // A light from the very side would need an endless shadow map.
            .direction = math.normalize(V3{ toward[0], @max(toward[1], 0.12), toward[2] }),
            .color = if (day >= 0) sunlight(day) else moonlight(-day),
            .day = day,
        };
    }

    /// The lower the sun, the more air its light goes through, which takes away blue first.
    fn sunlight(height: f32) V3 {
        const air = 1 / (height + 0.04);
        const left = @exp(-V3{ 0.06, 0.14, 0.30 } * splat(air));
        return left * splat(5.4 * std.math.clamp(height / 0.05, 0, 1));
    }

    fn moonlight(height: f32) V3 {
        return V3{ 0.10, 0.14, 0.24 } * splat(std.math.clamp((height - 0.05) / 0.2, 0, 1));
    }
};

/// The shadow map follows the eye in whole texels, so that the edges of shadows do not shimmer.
fn shadowMatrix(toward_light: V3, eye: V3, size: u32) [16]f32 {
    const side = math.normalize(math.cross(toward_light, .{ 0, 1, 0 }));
    const top = math.cross(side, toward_light);
    const texel = 2 * @as(f32, shadow_reach) / @as(f32, @floatFromInt(size));
    const aside = @round(math.dot(eye, side) / texel) * texel;
    const above = @round(math.dot(eye, top) / texel) * texel;

    const middle = side * splat(aside) + top * splat(above);
    const axes = [4]V3{ side / splat(shadow_reach), top / splat(shadow_reach), toward_light / splat(-shadow_depth), splat(0) };
    return matrix(axes, .{ 0, 0, 0.5, 1 }, middle);
}

/// From four rows and what is added to each, applied to positions relative to `origin`.
fn matrix(rows: [4]V3, add: [4]f32, origin: V3) [16]f32 {
    var out: [16]f32 = undefined;
    for (rows, add, 0..) |row, extra, i| {
        const numbers: [3]f32 = row;
        for (numbers, 0..) |number, column| out[column * 4 + i] = number;
        out[12 + i] = extra - math.dot(row, origin);
    }
    return out;
}
