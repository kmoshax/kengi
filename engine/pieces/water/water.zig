//! Water with waves that lift whatever swims in it: a sea that goes on to the horizon, and pools that end at their sides.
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

/// Water that fills a box up to its top. Its look says the same level.
pub const Pool = extern struct {
    low: [3]f32,
    high: [3]f32,
    look: Look,

    pub fn depth(self: *const Pool) f32 {
        return self.high[1] - self.low[1];
    }

    fn isAround(self: *const Pool, place: V3) bool {
        // Whoever stands on its floor is in it.
        const below_floor = 0.3;
        return place[0] > self.low[0] and place[0] < self.high[0] and
            place[2] > self.low[2] and place[2] < self.high[2] and
            place[1] > self.low[1] - below_floor;
    }
};

pub const most_pools = 64;

/// So much higher than its level the sea stands then. From one of them to the next it rises or falls steadily.
pub const Tide = extern struct { at: f32, rise: f32 };

pub const most_tides = 32;

/// What a game says about all its water.
pub const Wanted = struct {
    sea: ?struct { look: Look, ground: Coast.Ground, tides: []const Tide } = null,
    pools: []const Pool = &.{},

    /// Waves are made once, for the highest of all.
    fn waveHeight(self: Wanted) f32 {
        if (self.sea) |sea| return sea.look.height;
        var highest: f32 = 0.01;
        for (self.pools) |pool| highest = @max(highest, pool.look.height);
        return highest;
    }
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
    has_sea: bool,
    /// Of the sea.
    look: Look,
    tide_count: u32,
    tides: [most_tides]Tide,
    spared: layout.Spared,
    pool_count: u32,
    pools: [most_pools]Pool,
    wave_height: f32,
    waves: Waves,
    breakers: Breakers,
    coast: Coast,
    rings: Rings,
    pushes: Pushes,

    /// The water stays from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// Whether an earlier program made the same water. A few hundred points of the ground tell.
    pub fn isMade(self: *const Share, wanted: Wanted) bool {
        if (!self.is_there or self.pool_count != wanted.pools.len) return false;
        for (self.allPools(), wanted.pools) |*made, *pool| if (!std.meta.eql(made.*, pool.*)) return false;

        const sea = wanted.sea orelse return !self.has_sea;
        if (!self.has_sea or self.tide_count != sea.tides.len) return false;
        for (self.allTides(), sea.tides) |made, tide| if (!std.meta.eql(made, tide)) return false;
        return std.meta.eql(self.look, sea.look) and self.coast.isOver(sea.look.level, sea.ground);
    }

    pub fn make(self: *Share, wanted: Wanted) void {
        self.wave_height = wanted.waveHeight();
        self.waves = .init(self.wave_height);
        self.breakers = breakersFor(self.wave_height);

        self.has_sea = wanted.sea != null;
        if (wanted.sea) |sea| {
            self.look = sea.look;
            self.tide_count = @intCast(sea.tides.len);
            @memcpy(self.tides[0..sea.tides.len], sea.tides);
            self.coast.make(sea.look.level, sea.ground, .{ .wind = wind, .period = self.breakers.pause() });
        }
        self.pool_count = @intCast(wanted.pools.len);
        @memcpy(self.pools[0..wanted.pools.len], wanted.pools);

        self.rings.make();
        self.pushes.clear();
        self.is_there = true;
        self.version += 1;
    }

    pub fn allPools(self: *const Share) []const Pool {
        return self.pools[0..self.pool_count];
    }

    fn allTides(self: *const Share) []const Tide {
        return self.tides[0..self.tide_count];
    }

    /// How much higher the tide lifts the sea than its level at some moment, where nothing is spared.
    pub fn risen(self: *const Share, clock: f64) f32 {
        const tides = self.allTides();
        if (tides.len == 0) return 0;

        var last = tides[0];
        for (tides) |next| {
            if (clock < next.at) {
                const part = (clock - last.at) / @max(next.at - last.at, 1e-3);
                return std.math.lerp(last.rise, next.rise, math.clamp(@as(f32, @floatCast(part)), 0, 1));
            }
            last = next;
        }
        return last.rise;
    }

    /// The same at one place. coast.slang does this too.
    fn risenAt(self: *const Share, place: V2, clock: f64) f32 {
        const spared = self.spared;
        const everywhere = self.risen(clock);
        if (spared.steep == 0) return everywhere;
        return @min(@max((math.length(place - @as(V2, spared.middle)) - spared.within) * spared.steep, 0), everywhere);
    }

    /// Where the surface of the water with this look would be without waves, over or under a place.
    pub fn levelOf(self: *const Share, look: *const Look, place: V3, clock: f64) f32 {
        return if (look == &self.look) look.level + self.risenAt(.{ place[0], place[2] }, clock) else look.level;
    }

    /// The coast as the tide has made it.
    fn coastAt(self: *const Share, place: V2, clock: f64) Coast.Here {
        var here = self.coast.at(place);
        here.point.depth += self.risenAt(place, clock);
        return here;
    }

    /// The highest one that does not lie above the place.
    fn poolAt(self: *const Share, place: V3) ?*const Pool {
        var found: ?*const Pool = null;
        for (self.allPools()) |*pool| {
            if (!pool.isAround(place)) continue;
            if (found == null or pool.low[1] > found.?.low[1]) found = pool;
        }
        return found;
    }

    /// The water that a place belongs to, whether it is in it or above.
    pub fn lookAt(self: *const Share, place: V3) ?*const Look {
        if (self.poolAt(place)) |pool| return &pool.look;
        return if (self.has_sea) &self.look else null;
    }

    /// Beaches are reached by the longest waves, which come from far away.
    fn breakersFor(height: f32) Breakers {
        const pause = 1.7 * Waves.pauseFor(height);
        return .{ .height = height * 0.8, .count = @round(period / pause), .period = period };
    }

    /// The surface over a place at some moment, whether there is water or not.
    pub fn surface(self: *const Share, place: V3, clock: f64) Surface {
        const depth = if (self.poolAt(place)) |pool| pool.depth() else self.coastAt(.{ place[0], place[2] }, clock).point.depth;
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
        if (self.poolAt(place)) |pool| return self.surfaceOfPool(pool, on_map, time);

        const here = self.coastAt(on_map, clock);
        const open = self.waves.at(on_map, self.openShare(here.point), time);
        const breaker = self.breakers.at(here, time);

        const slope = open.slope + breaker.slope;
        return .{
            .height = self.levelOf(&self.look, place, clock) + open.height + breaker.height,
            .away = math.normalize(V3{ -slope[0], 1, -slope[1] }),
            .flow = open.flow + breaker.flow,
        };
    }

    fn surfaceOfPool(self: *const Share, pool: *const Pool, on_map: V2, time: f32) Surface {
        const point: layout.CoastPoint = .{ .depth = pool.depth(), .arrival = 0, .share = self.shareOf(pool.look), .chance = 0 };
        const open = self.waves.at(on_map, self.openShare(point), time);
        return .{
            .height = pool.look.level + open.height,
            .away = math.normalize(V3{ -open.slope[0], 1, -open.slope[1] }),
            .flow = open.flow,
        };
    }

    /// How much of the height of all waves some water has.
    pub fn shareOf(self: *const Share, look: Look) f32 {
        return look.height / self.wave_height;
    }

    /// How much of the waves of the open sea is at a place. They need water below them, and a lake makes a few of its own.
    fn openShare(self: *const Share, point: layout.CoastPoint) f32 {
        const in_lakes = 0.06;
        const depth = @max(point.depth, 0) / (self.wave_height * 1.5);
        return @max(point.share, in_lakes) * (1 - @exp(-depth * depth));
    }
};
