//! Where the eye is and what light there is.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const Camera = @import("bridge").Camera;
const Shared = @import("bridge").Shared;
const air = @import("air.zig");
const V3 = math.V3;
const splat = math.splat;

/// The start of what the shaders need to know. The rest is filled in by whoever has it. `offset` moves everything aside on the screen.
pub fn look(camera: Camera, shape: f32, offset: [2]f32, shared: *const Shared, time: f32) shaders.Frame {
    const eye: V3 = camera.position;
    const right, const up, const forward = math.rotation.axesOf(.{ .yaw = camera.yaw, .pitch = camera.pitch, .roll = camera.roll });
    const tan_y = @tan(camera.view * 0.5);
    const tan_x = tan_y * shape;
    // Depth is 1 at the near plane and falls toward 0 far away, which keeps precision where it is needed.
    const near = shaders.picture_begins;

    const sun_yaw, const sun_height, const dust = shared.sky;
    const around = air.with(dust);
    const light: Light = .at(sun_yaw, sun_height, around, eye[1]);
    return .{
        .view = matrix(.{
            right / splat(tan_x) + forward * splat(offset[0]),
            up / splat(-tan_y) + forward * splat(offset[1]),
            splat(0),
            forward,
        }, .{ 0, 0, near, 0 }, eye),
        .offset = offset,
        .eye = eye,
        .time = time,
        .sun_direction = light.direction,
        .day = light.day,
        .sun_light = light.color,
        .ground = shared.ground,
        .dust = dust,
        .air = around,
        .right = right,
        .tan_x = tan_x,
        .up = up,
        .tan_y = tan_y,
        .forward = forward,
        .colourfulness = switch (shared.film) {
            .natural => 1,
            .vivid => 1.28,
        },
        .takes = splat(shared.film_speed) / daylightOf(shared.white),
    };
}

/// At night the light comes from the moon, opposite the sun. Near the horizon both are too weak to matter.
const Light = struct {
    direction: V3,
    color: V3,
    /// How high the sun is, from -1 to 1.
    day: f32,

    fn at(yaw: f32, height: f32, around: shaders.Air, eye_height: f32) Light {
        const nobody_chose = height > 8;
        const sun = if (nobody_chose) math.normalize(V3{ 0.55, 0.62, 0.40 }) else math.aim(yaw, height);
        const day = sun[1];
        const toward = if (day >= 0) sun else -sun;
        return .{
            // A light from the very side would need an endless shadow map.
            .direction = math.normalize(V3{ toward[0], @max(toward[1], 0.12), toward[2] }),
            .color = if (day >= 0) air.sunlight(around, eye_height, day) else moonlight(-day),
            .day = day,
        };
    }

    fn moonlight(height: f32) V3 {
        return V3{ 0.10, 0.14, 0.24 } * splat(std.math.clamp((height - 0.05) / 0.2, 0, 1));
    }
};

/// The colour of daylight of so many kelvin, as bright as white (CIE 015:2018, illuminants of the D series).
fn daylightOf(kelvin: f32) V3 {
    const t = 1000 / kelvin;
    const x = if (kelvin < 7000) 0.244063 + t * (0.09911 + t * (2.9678 - t * 4.6070)) else 0.237040 + t * (0.24748 + t * (1.9018 - t * 2.0064));
    const y = x * (2.870 - 3 * x) - 0.275;
    const seen: V3 = .{ x / y, 1, (1 - x - y) / y };
    return .{
        math.dot(seen, V3{ 3.2406, -1.5372, -0.4986 }),
        math.dot(seen, V3{ -0.9689, 1.8758, 0.0415 }),
        math.dot(seen, V3{ 0.0557, -0.2040, 1.0570 }),
    };
}

/// From four rows and what is added to each, applied to positions relative to `origin`.
pub fn matrix(rows: [4]V3, add: [4]f32, origin: V3) [16]f32 {
    var out: [16]f32 = undefined;
    for (rows, add, 0..) |row, extra, i| {
        const numbers: [3]f32 = row;
        for (numbers, 0..) |number, column| out[column * 4 + i] = number;
        out[12 + i] = extra - math.dot(row, origin);
    }
    return out;
}
