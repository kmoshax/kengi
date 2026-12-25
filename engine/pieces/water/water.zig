//! A sea, or a lake, with waves that lift whatever swims in it. It has one level everywhere, and goes on to the horizon.
const std = @import("std");
const math = @import("math");
const V2 = math.V2;
const V3 = math.V3;

pub const layout = @import("layout.zig");
pub const Breakers = @import("breakers.zig").Breakers;
pub const Coast = @import("coast.zig").Coast;
pub const Push = @import("pushes.zig").Push;
pub const Pushes = @import("pushes.zig").Pushes;
pub const Trail = @import("pushes.zig").Trail;
pub const examine = @import("examine.zig").look;
pub const Rings = @import("rings.zig").Rings;
pub const Waves = @import("waves.zig").Waves;
pub const inPeriod = @import("waves.zig").inPeriod;
const period = @import("waves.zig").period;
const wind = @import("waves.zig").wind;

/// What a game says about its water.
pub const Look = extern struct {
    /// How high it stands without waves.
    level: f32,
    /// Of the large waves out on the sea, from trough to crest.
    height: f32,
    /// How much of each colour of light comes back from deep water.
    color: [3]f32,
    /// Nothing is seen in it from farther away.
    sight: f32,
};

/// What the water does over one place.
pub const Surface = struct {
    height: f32,
    /// Straight out of the water.
    away: V3,
    /// Where the water itself goes, in metres each second.
    flow: V3,
};

/// All that is known about it, in the memory that the game shares with the engine.
pub const Share = extern struct {
    is_there: bool,
    /// Goes up when it was made again.
    version: u32,
    look: Look,
    waves: Waves,
    breakers: Breakers,
    coast: Coast,
    rings: Rings,
    pushes: Pushes,

    /// The water stays from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// Whether an earlier program made the same water. A few hundred points of the ground tell.
    pub fn isMade(self: *const Share, look: Look, ground: Coast.Ground) bool {
        return self.is_there and std.meta.eql(self.look, look) and self.coast.isOver(look.level, ground);
    }

    pub fn make(self: *Share, look: Look, ground: Coast.Ground) void {
        self.look = look;
        self.waves = .init(look.height);
        self.breakers = breakersFor(look.height);
        self.coast.make(look.level, ground, .{ .wind = wind, .period = self.breakers.pause() });
        self.rings.make();
        self.pushes.clear();
        self.is_there = true;
        self.version += 1;
    }

    /// Beaches are reached by the longest waves, which come from far away.
    fn breakersFor(height: f32) Breakers {
        const pause = 1.7 * Waves.pauseFor(height);
        return .{ .height = height * 0.8, .count = @round(period / pause), .period = period };
    }

    /// The surface over a place at some moment, whether there is water or not.
    pub fn surface(self: *const Share, place: V3, clock: f64) Surface {
        const depth = self.coast.at(.{ place[0], place[2] }).point.depth;
        const wake = self.pushes.at(&self.rings, .{ place[0], place[2] }, inPeriod(clock));
        const share = wakeShare(depth);

        var here = self.surfaceOfWaves(place, clock);
        const flat = here.away / math.splat(here.away[1]);
        here.height += wake.height * share;
        here.away = math.normalize(flat - V3{ wake.slope[0] * share, 0, wake.slope[1] * share });
        here.flow[1] += wake.rising * share;
        return here;
    }

    /// Wakes end at the shore, and there is little of them where the water is shallow.
    fn wakeShare(depth: f32) f32 {
        const deep = @max(depth, 0) / (@as(f32, layout.wake_needs_cm) / 100);
        return 1 - @exp(-deep * deep);
    }

    /// The same without the wakes of whatever moves in it.
    pub fn surfaceOfWaves(self: *const Share, place: V3, clock: f64) Surface {
        const on_map: V2 = .{ place[0], place[2] };
        const time = inPeriod(clock);
        const here = self.coast.at(on_map);
        const open = self.waves.at(on_map, self.openShare(here.point), time);
        const breaker = self.breakers.at(here, time);

        const slope = open.slope + breaker.slope;
        return .{
            .height = self.look.level + open.height + breaker.height,
            .away = math.normalize(V3{ -slope[0], 1, -slope[1] }),
            .flow = open.flow + breaker.flow,
        };
    }

    /// How much of the waves of the open sea is at a place. They need water below them, and a lake makes a few of its own.
    fn openShare(self: *const Share, point: layout.CoastPoint) f32 {
        const in_lakes = 0.06;
        const depth = @max(point.depth, 0) / (self.look.height * 1.5);
        return @max(point.share, in_lakes) * (1 - @exp(-depth * depth));
    }
};
