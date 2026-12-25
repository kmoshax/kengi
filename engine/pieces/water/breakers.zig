//! Waves that come in, rise over shallow ground, break, and run up the beach.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const Coast = @import("coast.zig").Coast;
const V2 = math.V2;
const V3 = math.V3;

const gravity = 9.81;

pub const Breakers = extern struct {
    /// Before they feel the ground, from trough to crest.
    height: f32,
    /// How many come in before everything begins again, and in how many seconds.
    count: f32,
    period: f32,

    /// The water of one of them over a place.
    pub const Water = struct { height: f32, slope: V2, flow: V3 };

    /// Seconds from one to the next.
    pub fn pause(self: Breakers) f32 {
        return self.period / self.count;
    }

    /// How many came in since everything began.
    pub fn beat(self: Breakers, time: f32) f32 {
        return time / self.pause();
    }

    /// breakers.slang does the same.
    pub fn at(self: Breakers, here: Coast.Here, time: f32) Water {
        const point = here.point;
        const since = self.beat(time) - point.arrival;
        const number = @round(since);
        const late = since - number;

        const incoming = self.height * point.share * self.ownHeight(number, point.chance) * nearShore(point.depth);
        const risen = incoming * @min(std.math.pow(f32, 4 / @max(point.depth, 0.2), 0.25), 1.5);
        const most = @max(point.depth, 0) * 0.6 + incoming * 0.4;
        if (most < 1e-4) return .{ .height = 0, .slope = @splat(0), .flow = @splat(0) };
        const too_high = risen / most;
        const height = risen / std.math.pow(f32, 1 + std.math.pow(f32, too_high, 4), 0.25);
        const broken = smooth((too_high - 0.6) / 0.5);

        // It gets steep in front, and flat behind.
        const wide = if (late < 0) std.math.lerp(0.16, 0.03, broken) else std.math.lerp(0.16, 0.24, broken);
        const shape = @exp(-(late / wide) * (late / wide));
        const steep = -2 * late / (wide * wide) * shape;
        const surge = height * (shape - 0.3) * @sqrt(gravity / @max(point.depth + height, 0.3));
        const way = here.onward / @as(V2, @splat(@max(math.length(here.onward), 1e-6)));
        return .{
            .height = height * (shape - layout.breakers_sink),
            .slope = here.onward * @as(V2, @splat(-steep * height)),
            .flow = .{ way[0] * surge, steep * height / self.pause(), way[1] * surge },
        };
    }

    /// One is high here and low there, the next the other way round.
    fn ownHeight(self: Breakers, number: f32, chance: f32) f32 {
        const in_period = number - self.count * @floor(number / self.count);
        return 0.7 + 0.3 * @sin(std.math.tau * (chance * 2 + in_period * 0.618));
    }

    fn nearShore(depth: f32) f32 {
        return smooth((layout.breakers_from - depth) / (layout.breakers_from - 2.5));
    }

    fn smooth(value: f32) f32 {
        const part = math.clamp(value, 0, 1);
        return part * part * (3 - 2 * part);
    }
};
