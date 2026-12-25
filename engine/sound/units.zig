//! Numbers that every part of this package counts with.
const std = @import("std");

/// Samples in a second.
pub const rate = 48_000;
/// So many are mixed at once: 5.3 ms.
pub const block = 256;
/// Metres in a second, at 20 degrees.
pub const speed_of_sound = 343.0;

/// Three bands of pitch are enough for walls, air and rooms. These are where one ends and the next begins, and one pitch in each.
pub const edges = [2]f32{ 400, 3000 };
pub const middles = [3]f32{ 160, 1100, 6000 };
pub const Bands = [3]f32;

/// Decibels that air takes from each band on one metre (ISO 9613, for 20 degrees).
const air = Bands{ 0.0005, 0.005, 0.05 };

/// The part of the pressure that air leaves after so many metres.
pub fn airOver(metres: f32) Bands {
    var left: Bands = undefined;
    for (&left, air) |*band, lost| band.* = fromDecibels(-lost * metres);
    return left;
}

pub fn seconds(samples: anytype) f32 {
    return @as(f32, @floatFromInt(samples)) / rate;
}

/// How much louder the pressure is.
pub fn fromDecibels(louder: f32) f32 {
    return std.math.pow(f32, 10, louder / 20);
}

pub fn decibels(pressure: f32) f32 {
    return 20 * @log10(@max(pressure, 1e-9));
}

/// A pressure of 1 Pa is this loud.
pub const one_pascal = 94.0;

pub fn pressureOf(loudness: f32) f32 {
    return fromDecibels(loudness - one_pascal);
}

pub fn loudnessOf(pressure: f32) f32 {
    return decibels(pressure) + one_pascal;
}
