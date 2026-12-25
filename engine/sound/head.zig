//! What a head does to a sound before it arrives in the two ears: a ball with an ear on each side (Brown and Duda 1997).
const std = @import("std");
const math = @import("math");
const units = @import("units.zig");
const V3 = math.V3;

/// From the middle of the head to an ear.
const radius = 0.0875;
/// The ear on the other side still hears this part of the highest pitches.
const least_shadow = 0.1;

/// The outer ear sends a few short echoes into the inner one, and how late they come tells how high something is.
pub const taps = 5;
/// How loud they are. The two wrote 0.5, -1, 0.5, -0.25 and 0.25. Whoever listens with speakers hears them twice, so they are weaker here.
pub const tap_loudness = [taps]f32{ 0.3, -0.6, 0.3, -0.15, 0.15 };
const tap_width = [taps]f32{ 1, 5, 5, 5, 5 };
const tap_delay = [taps]f32{ 2, 4, 7, 11, 13 };
const tap_height = [taps]f32{ 1, 0.5, 0.5, 0.5, 0.5 };
/// They counted in samples of another rate.
const their_rate = 44_100;

/// No delay is longer than this, in samples.
pub const longest_ear_delay = 33;
pub const longest_tap_delay = 21;

/// How one direction reaches the ears. Delays are in samples.
pub const Hearing = struct {
    /// For the left and the right ear.
    delay: [2]f32,
    /// The part that is left of the highest pitches, from 0.1 to 2.
    bright: [2]f32,
    taps: [taps]f32,
    /// The part that is left of high pitches in both ears, because an ear opens to the front.
    behind: f32,

    /// In the middle of the head.
    pub const inside: Hearing = .{ .delay = @splat(0), .bright = @splat(1), .taps = @splat(0), .behind = 1 };
};

/// `way` leads from the middle of the head to the sound: how far right, up and forward, with a length of 1.
pub fn hear(way: V3) Hearing {
    const right, const up, const forward = @as([3]f32, way);
    const aside = std.math.clamp(right, -1, 1);

    var result: Hearing = undefined;
    for ([2]f32{ -aside, aside }, 0..) |toward, ear| {
        // Around the ball to the far ear, and straight to the near one.
        const detour = if (toward >= 0) 1 - toward else 1 + std.math.asin(-toward);
        result.delay[ear] = detour * radius / units.speed_of_sound * units.rate;
        result.bright[ear] = @max(least_shadow, 1 + toward);
    }

    const side = std.math.asin(aside);
    const flat = @sqrt(@max(1e-6, 1 - aside * aside));
    const height = std.math.asin(std.math.clamp(up / flat, -1, 1));
    for (&result.taps, tap_width, tap_delay, tap_height) |*delay, wide, after, by_height| {
        const later = wide * @cos(side / 2) * @sin(by_height * (std.math.pi / 2.0 - height)) + after;
        delay.* = @max(0, later) * units.rate / their_rate;
    }

    result.behind = 1 - 0.22 * (1 - forward);
    return result;
}

/// Low pitches bend around the head, and high ones do not: `(bright s + turn) / (s + turn)`, for one sample after the other. The next
/// one is `now * new + last * old + back * heard`, where the first two depend on how bright it is.
pub const Shadow = struct {
    const turn = 2.0 * units.speed_of_sound / radius;
    const twice = 2.0 * @as(f32, units.rate);

    pub const back = (twice - turn) / (twice + turn);

    pub fn now(bright: f32) f32 {
        return (twice * bright + turn) / (twice + turn);
    }

    pub fn last(bright: f32) f32 {
        return (turn - twice * bright) / (twice + turn);
    }
};
