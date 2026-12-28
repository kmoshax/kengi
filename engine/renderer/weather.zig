//! Rain, snow, sand and clouds: what the shaders need to know about them, and drawing what falls.
const std = @import("std");
const bridge = @import("bridge");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Drawing = drawing.Drawing;
const V3 = math.V3;
const splat = math.splat;

/// 50 mm in an hour, which is a cloudburst.
const hardest_rain = 50;
/// Sand swallows blue light.
const copper: V3 = .{ 1.38, 0.94, 0.46 };

pub const Weather = struct {
    pipelines: Pipelines = .{},
    rain_fallen: V3 = splat(0),
    snow_fallen: V3 = splat(0),

    pub const Pipelines = drawing.Pipelines("falling", .{
        .rain = Drawing{ .vertex = "rainVertex", .pixel = "fallingPixel", .passes = true },
        .snow = Drawing{ .vertex = "snowVertex", .pixel = "fallingPixel", .passes = true },
        .splashes = Drawing{ .vertex = "splashVertex", .pixel = "splashPixel", .passes = true },
    });

    /// `dt` is how many seconds have passed since the last picture.
    pub fn describe(self: *Weather, frame: *shaders.Frame, said: bridge.Weather, dt: f32) void {
        const wind: V3 = said.wind;
        const rain_way = wind - V3{ 0, rainSpeed(said.rain), 0 };
        const snow_way = wind - V3{ 0, 1.1, 0 };
        self.rain_fallen = further(self.rain_fallen, rain_way, dt);
        self.snow_fallen = further(self.snow_fallen, snow_way, dt);

        const sand = smoothstep(0, 0.7, said.sand);
        const closed = @max(smoothstep(0.6, 1, said.clouds), sand);
        frame.weather = .{
            .rain = said.rain,
            .snow = said.snow,
            .wet = said.wet,
            .white = said.white,
            .clouds = said.clouds,
            .closed = closed,
            .mist = mistOf(said),
            .shelter = said.shelter,
            .lets = std.math.lerp(V3{ 0.95, 1, 1.05 }, copper, splat(sand)),
            .sand = sand,
            .cover = coverOf(frame, said),
            .shows = std.math.lerp(0.03, 0.002, @min((said.rain + said.snow + said.sand) * 2, 1)),
            .toward_sky = towardSky(if (said.rain >= said.snow) rain_way else snow_way),
            .rain_way = rain_way,
            .rain_fallen = self.rain_fallen,
            .snow_way = snow_way,
            .snow_fallen = self.snow_fallen,
            .is_there = @intFromBool(isThere(said)),
        };
        const sun_through = 1 - 0.985 * closed;
        frame.sun_light = @as(V3, frame.sun_light) * splat(sun_through);
    }

    /// Whether anything falls, or lies there since it did.
    pub fn isThere(said: bridge.Weather) bool {
        return @max(said.rain, said.snow, said.wet, said.white) > 0;
    }

    fn further(fallen: V3, way: V3, dt: f32) V3 {
        const again = splat(shaders.falls_again);
        const now = fallen + way * splat(dt);
        return now - @floor(now / again) * again;
    }

    fn towardSky(way: V3) V3 {
        const steady = 0.4;
        return -math.normalize(way * V3{ steady, 1, steady });
    }

    /// Metres in a second. The harder it rains, the larger are the drops (Marshall and Palmer, "The distribution of raindrops with size",
    /// 1948), and the faster do they fall (Atlas and others, "Doppler radar characteristics of precipitation", 1973).
    fn rainSpeed(rain: f32) f32 {
        const usual_size = 0.895 * std.math.pow(f32, @max(rain * hardest_rain, 0.5), 0.21);
        return 9.65 - 10.3 * @exp(-0.6 * usual_size);
    }

    /// In a cloudburst one sees less than a kilometre far, in thick snow only a few hundred metres, and in a sandstorm one hundred.
    fn mistOf(said: bridge.Weather) f32 {
        return 0.0035 * std.math.pow(f32, said.rain, 0.67) + 0.010 * said.snow + 0.040 * said.sand * said.sand;
    }

    /// About a fifth of the light of the sun or the moon comes through clouds, and less when they are full of water. Snow on the ground throws most of it back up,
    /// and the clouds some of that down again, and so on.
    fn coverOf(frame: *const shaders.Frame, said: bridge.Weather) V3 {
        const back_and_forth = 1 / (1 - 0.8 * 0.55 * said.white);
        const comes_through = std.math.lerp(0.24, 0.17, said.rain) * back_and_forth;
        const sun: V3 = frame.sun_light;
        const height = @max(frame.sun_direction[1], 0.1);
        const all = sun * splat(height);
        const gray = @reduce(.Add, all) / 3;
        const from_above_only = 9.0 / 7.0;
        return std.math.lerp(all, splat(gray), splat(0.75)) * splat(comes_through * from_above_only);
    }

    /// Into a picture of its own. Light rain has fewer drops, and not fainter ones.
    pub fn draw(self: *const Weather, canvas: *const drawing.Canvas) void {
        const weather = &canvas.frame.weather;
        const layers = shaders.fall_layers;
        self.drawSome(canvas, .rain, layers * shaders.most_falling, std.math.pow(f32, weather.rain, 0.7));
        self.drawSome(canvas, .splashes, shaders.most_splashes, std.math.pow(f32, weather.rain, 0.7));
        self.drawSome(canvas, .snow, layers * shaders.most_falling, weather.snow);
    }

    fn drawSome(self: *const Weather, canvas: *const drawing.Canvas, way: Pipelines.Way, most: f32, share: f32) void {
        const corners = 6;
        const count: u32 = @intFromFloat(most * std.math.clamp(share, 0, 1));
        if (count == 0) return;
        vk.use(canvas.commands, self.pipelines.get(way));
        vk.device.CmdDraw(canvas.commands, corners, count, 0, 0);
    }
};

fn smoothstep(from: f32, to: f32, value: f32) f32 {
    const share = std.math.clamp((value - from) / (to - from), 0, 1);
    return share * share * (3 - 2 * share);
}
