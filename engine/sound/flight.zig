//! Something that flies past in a straight line.
const std = @import("std");
const math = @import("math");
const speed_of_sound = @import("units.zig").speed_of_sound;
const V3 = math.V3;

/// Where and when the sound that reaches an ear left it.
pub const Heard = struct {
    from: V3,
    /// Seconds after it began to fly.
    after: f32,
    /// In pressure, against something that gets quieter as every other sound does.
    louder: f32,
};

/// What is faster than sound drags a cone behind it, and is heard when the cone arrives (Maher 2006). Whoever is behind where it began, or
/// ahead of where it ended, hears nothing of it.
pub fn heardFrom(ear: V3, from: V3, to: V3, speed: f32) ?Heard {
    const way = to - from;
    const length = math.length(way);
    if (length < 1e-3 or speed <= 0) return null;
    const along = way / math.splat(length);
    const nearest = math.dot(ear - from, along);
    const miss = @max(0.3, math.length(ear - from - along * math.splat(nearest)));

    if (speed <= speed_of_sound) {
        const place = math.clamp(nearest, 0, length);
        return .{ .from = from + along * math.splat(place), .after = place / speed, .louder = 1 };
    }

    const cosine = speed_of_sound / speed;
    const sine = @sqrt(1 - cosine * cosine);
    const place = nearest - miss * cosine / sine;
    if (place < 0 or place > length) return null;

    // It fades more slowly than from a point: with the distance to the power of 3/4 (Whitham, in Flamme and Murphy 2019).
    const distance = miss / sine;
    return .{ .from = from + along * math.splat(place), .after = place / speed, .louder = distance / std.math.pow(f32, miss, 0.75) };
}
