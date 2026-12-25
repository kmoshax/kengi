//! Splashes that a game tells of. It says each in several pictures, as with sounds, and the water is pushed once.
const math = @import("math");
const movers = @import("movers.zig");
const piece = @import("water");
const V3 = math.V3;

/// A game may say it for so many seconds.
const said_for = 0.25;

const Splash = struct { place: V3 = @splat(0), began: f64 = -1e9 };

var last: [64]Splash = @splat(.{});
var count: usize = 0;

pub fn forget() void {
    last = @splat(.{});
}

pub fn add(share: *piece.Share, place: V3, age: f32, wide: f32, speed: f32, clock: f64) void {
    if (age < 0 or age > said_for) return;
    const began = clock - age;
    for (&last) |*known| if (isSame(known, place, began)) return;

    last[count % last.len] = .{ .place = place, .began = began };
    count += 1;
    _ = movers.splash(share, .none, place, wide / 2, speed, began);
}

/// Whoever caused it guessed the place at first, and then heard it a little differently from whoever runs the match.
fn isSame(known: *const Splash, place: V3, began: f64) bool {
    return @abs(known.began - began) < 0.04 and math.length(known.place - place) < 0.5;
}
