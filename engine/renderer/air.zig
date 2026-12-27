//! What the air does to sunlight: the colour of the sun behind it, and the clear sky. The shaders measure that anew when it has changed.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const c = vk.c;
const V3 = math.V3;
const splat = math.splat;

pub const Air = struct {
    pipelines: Pipelines = .{},
    /// Around from the sun to the other side, and up from the horizon.
    sky: vk.Image,
    /// Light that was sent aside more than once, at a few heights.
    scattered: vk.Buffer(shaders.Scattered),
    /// What the sky was measured for.
    measured: ?Cause = null,

    const Pipelines = drawing.Pipelines("atmosphere", .{
        .scatter = drawing.Computing{ .shader = "scatterAgain" },
        .sky = drawing.Computing{ .shader = "measureSky" },
    });

    pub fn init(gpu: *vk.Gpu) !Air {
        const sky: vk.Image = try .init(gpu, .{
            .width = shaders.sky_around,
            .height = shaders.sky_up,
            .format = drawing.hdr_format,
            .usage = c.VK_IMAGE_USAGE_STORAGE_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
        });
        errdefer sky.free(gpu);

        vk.discard(try gpu.beginAlone(), sky);
        try gpu.runAlone();
        return .{ .sky = sky, .scattered = try .init(gpu, shaders.air_heights, .gpu) };
    }

    pub fn free(self: *const Air, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.scattered.free(gpu);
        self.sky.free(gpu);
    }

    pub fn compute(self: *Air, commands: c.VkCommandBuffer, frame: *const shaders.Frame) void {
        const cause: Cause = .of(frame);
        if (self.measured) |before| if (cause.looksLike(before)) return;
        self.measured = cause;

        const together = 8;
        vk.compute(commands, self.pipelines.get(.scatter), 1, 1);
        vk.compute(commands, self.pipelines.get(.sky), shaders.sky_around / together, shaders.sky_up / together);
    }
};

/// All that the look of the clear sky depends on.
const Cause = struct {
    /// How high the sun stands, from -1 to 1.
    day: f32,
    eye_height: f32,
    haze: f32,
    /// Counts up now and then, because somebody may have changed the shader.
    age: u32,

    const pictures_between = 256;

    fn of(frame: *const shaders.Frame) Cause {
        return .{ .day = frame.day, .eye_height = frame.eye[1], .haze = frame.air.haze_takes[1], .age = frame.tick / pictures_between };
    }

    fn looksLike(self: Cause, other: Cause) bool {
        const same_day = @abs(self.day - other.day) < 0.0004;
        const same_height = @abs(self.eye_height - other.eye_height) < 4;
        const same_haze = @abs(self.haze - other.haze) <= 0.005 * other.haze;
        return same_day and same_height and same_haze and self.age == other.age;
    }
};

/// The air with so much dust in it, from 0 to 1. One can see 40 kilometres far on a clear day, and less than one in a storm.
pub fn with(dust: f32) shaders.Air {
    const thickness = 1e-4 * std.math.pow(f32, 50, dust);
    // Fine droplets take blue light first, and coarse dust takes all alike but sends on less of the blue.
    const taken = std.math.lerp(V3{ 0.72, 1.0, 1.35 }, splat(1), splat(dust));
    const sent = std.math.lerp(V3{ 0.96, 0.96, 0.96 }, V3{ 0.97, 0.92, 0.83 }, splat(dust));
    return .{ .haze_sends = taken * sent * splat(thickness), .haze_takes = taken * splat(thickness) };
}

/// The light of the sun that is left where the eye is, when it stands so high: from -1 to 1.
pub fn sunlight(air: shaders.Air, eye_height: f32, sun_height: f32) V3 {
    const steps = 32;
    const ends = 80e3;

    const begin = std.math.clamp(eye_height, 1, ends / 2.0);
    const radius = air.earth + begin;
    const along = radius * sun_height;
    const far = @sqrt(along * along + (ends - begin) * (ends + begin + 2 * air.earth)) - along;

    var taken: V3 = splat(0);
    for (0..steps) |i| {
        const part = (@as(f32, @floatFromInt(i)) + 0.5) / steps;
        const here = far * part * part;
        const longer = here * (here + 2 * along);
        const height = begin + longer / (@sqrt(radius * radius + longer) + radius);

        const ozone = @max(0, 1 - @abs(height - air.ozone_height) / air.ozone_reach);
        const takes = @as(V3, air.gas) * splat(@exp(-height * air.gas_falls)) +
            @as(V3, air.haze_takes) * splat(@exp(-height * air.haze_falls)) + @as(V3, air.ozone) * splat(ozone);
        taken += takes * splat(far * 2 * part / steps);
    }
    // The sun sinks behind the horizon within a few minutes.
    return @as(V3, air.sun) * @exp(-taken) * splat(std.math.clamp(sun_height / 0.02, 0, 1));
}
