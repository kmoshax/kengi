//! Tells the engine what the weather is.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");

pub fn showWeather(weather: anytype, wet: f64, white: f64, shelter: f64) void {
    const to = engine.canvas() orelse return;
    to.shared.weather = .{
        .rain = share(weather.rain),
        .snow = share(weather.snow),
        .sand = share(weather.sand),
        .shelter = @floatCast(shelter),
        .wet = share(wet),
        .white = share(white),
        .clouds = share(weather.clouds),
        .wind = @as(math.V3, @floatCast(weather.wind)),
    };
}

/// Where the last picture was taken from.
pub fn lastEye() @Vector(3, f64) {
    const from = engine.canvas() orelse return @splat(0);
    return @as(math.V3, from.shared.camera.position);
}

fn share(value: f64) f32 {
    return @floatCast(std.math.clamp(value, 0, 1));
}
