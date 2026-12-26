//! Tells the engine what the weather is.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");

pub fn showWeather(weather: anytype, wet: f64, white: f64) void {
    const to = engine.canvas() orelse return;
    to.shared.weather = .{
        .rain = share(weather.rain),
        .snow = share(weather.snow),
        .wet = share(wet),
        .white = share(white),
        .clouds = share(weather.clouds),
        .wind = @as(math.V3, @floatCast(weather.wind)),
    };
}

fn share(value: f64) f32 {
    return @floatCast(std.math.clamp(value, 0, 1));
}
