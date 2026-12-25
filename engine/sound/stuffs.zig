//! What walls do to a sound. The numbers are chosen, not measured. Smooth walls take less than this, but a level has fewer cracks, rags and
//! chairs than a real place, and somebody has to take their part.
const Stuff = @import("physics").Stuff;
const Bands = @import("units.zig").Bands;

/// The part of the energy that does not come back.
pub fn swallowed(stuff: Stuff) Bands {
    return switch (stuff) {
        .stone => .{ 0.07, 0.08, 0.12 },
        .wood => .{ 0.18, 0.13, 0.13 },
        .metal => .{ 0.08, 0.08, 0.1 },
        .glass => .{ 0.2, 0.06, 0.04 },
        .water => .{ 0.01, 0.01, 0.03 },
        .earth => .{ 0.2, 0.5, 0.6 },
        .sand => .{ 0.2, 0.4, 0.5 },
        .grass, .leaves => .{ 0.1, 0.4, 0.6 },
        .cloth => .{ 0.1, 0.4, 0.6 },
        .snow => .{ 0.4, 0.8, 0.9 },
        else => .{ 0.1, 0.12, 0.15 },
    };
}

/// Kilograms in a cubic metre. The heavier a wall is, the less goes through it.
pub fn weight(stuff: Stuff) f32 {
    return switch (stuff) {
        .stone => 2000,
        .metal => 7800,
        .glass => 2500,
        .earth, .sand => 1600,
        .water => 1000,
        .wood => 600,
        .snow => 300,
        .cloth, .grass, .leaves => 100,
        else => 1400,
    };
}
