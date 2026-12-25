//! A sea, or a lake, with waves that lift whatever swims in it. It has one level everywhere, and goes on to the horizon.
const math = @import("math");
const V2 = math.V2;
const V3 = math.V3;

pub const layout = @import("layout.zig");
pub const Reach = @import("reach.zig").Reach;
pub const Surface = @import("waves.zig").Surface;
pub const Waves = @import("waves.zig").Waves;

/// What a game says about its water, in the memory that it shares with the engine.
pub const Share = extern struct {
    is_there: bool,
    /// How high it stands without waves.
    level: f32,
    /// How much of each colour of light comes back from deep water.
    color: [3]f32,
    /// The share of each colour that is lost on every metre.
    thickness: [3]f32,
    waves: Waves,
    reach: Reach,

    /// Water has the colour that it takes away last. That one is gone nearly for good after `sight` metres.
    pub fn thicknessOf(color: V3, sight: f32) V3 {
        const gone = 3;
        const least = 0.15;
        const share = color / math.splat(@reduce(.Max, color));
        return math.splat(gone * (1 + least) / sight) / (share + math.splat(least));
    }

    /// The water stays from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// The surface over a place at some moment, whether there is water or not.
    pub fn surface(self: *const Share, place: V3, clock: f64) Surface {
        const on_map: V2 = .{ place[0], place[2] };
        var found = self.waves.surface(on_map, self.reach.at(on_map), clock);
        found.height += self.level;
        return found;
    }
};
