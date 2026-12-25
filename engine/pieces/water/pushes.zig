//! Whatever moves in water pushes it aside, again and again. The height at a place is the sum of the rings that are there now, so whoever
//! knows the pushes knows it for every moment, and nothing has to be worked out step by step. Out of many pushes in a row comes the wake
//! of a ship, also of one that turns.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const Rings = @import("rings.zig").Rings;
const period = @import("waves.zig").period;
const V2 = math.V2;

const gravity = 9.81;

pub const Push = struct {
    place: V2,
    /// Metres from its middle to where it is much weaker.
    size: f32,
    /// How deep it would press the water, if the water did not flow back.
    depth: f32,
    /// Which way it went, in metres per second.
    way: V2 = @splat(0),
    /// How much air it mixes into the water, from 0 to 1. Foam is made of it.
    air: f32,
};

const together = 8;
const most_trails = layout.most_pushes / together;
const Many = @Vector(together, f32);
const Flags = @Vector(together, bool);

/// What a mover holds to go on with its trail. Nothing for whoever has not pushed yet.
pub const Trail = enum(u32) { none = std.math.maxInt(u32), _ };

/// A few pushes in a row by the same mover. They lie close together, so one circle tells whether any of them reaches a place.
const Pushed = extern struct {
    x: [together]f32,
    z: [together]f32,
    size: [together]f32,
    depth: [together]f32,
    way_x: [together]f32,
    way_z: [together]f32,
    air: [together]f32,
    /// When it was, in seconds of the period.
    began: [together]f32,
};

/// The last trails, round and round. The circles stand apart, so that many are asked at once.
pub const Pushes = extern struct {
    trails: [most_trails]Pushed,
    /// How many pushes there are in each. 0 when they are over.
    counts: [most_trails]u32,
    middle_x: [most_trails]f32,
    middle_z: [most_trails]f32,
    /// Around the places of its pushes.
    radius: [most_trails]f32,
    /// The largest of its pushes, and when the first one was.
    size: [most_trails]f32,
    began: [most_trails]f32,
    /// How many there were since the match began. The number of a trail in its mover's hand counts them too.
    count: u32,

    pub fn clear(self: *Pushes) void {
        self.counts = @splat(0);
        self.count = 0;
    }

    /// Gives what the mover has to hold for its next push.
    pub fn add(self: *Pushes, trail: Trail, push: Push, time: f32) Trail {
        const number = if (self.goesOn(trail)) @backingInt(trail) else self.begin(push, time);
        const index = number % most_trails;
        const last = self.counts[index];
        const pushed = &self.trails[index];
        pushed.x[last] = push.place[0];
        pushed.z[last] = push.place[1];
        pushed.size[last] = push.size;
        pushed.depth[last] = push.depth;
        pushed.way_x[last] = push.way[0];
        pushed.way_z[last] = push.way[1];
        pushed.air[last] = push.air;
        pushed.began[last] = time;

        const away = math.length(push.place - V2{ self.middle_x[index], self.middle_z[index] });
        self.radius[index] = @max(self.radius[index], away);
        self.size[index] = @max(self.size[index], push.size);
        self.counts[index] = last + 1;
        return @fromBackingInt(number);
    }

    fn goesOn(self: *const Pushes, trail: Trail) bool {
        if (trail == .none) return false;
        const number = @backingInt(trail);
        if (number >= self.count or self.count - number > most_trails) return false;
        const count = self.counts[number % most_trails];
        return count > 0 and count < together;
    }

    fn begin(self: *Pushes, push: Push, time: f32) u32 {
        self.forgetOld(time);
        const number = self.count;
        const index = number % most_trails;
        self.trails[index] = std.mem.zeroes(Pushed);
        self.counts[index] = 0;
        self.middle_x[index] = push.place[0];
        self.middle_z[index] = push.place[1];
        self.radius[index] = 0;
        self.size[index] = push.size;
        self.began[index] = time;
        self.count += 1;
        return number;
    }

    fn forgetOld(self: *Pushes, time: f32) void {
        for (&self.counts, 0..) |*count, index| {
            var lives = false;
            for (0..count.*) |place| lives = lives or isAlive(&self.trails[index], place, time);
            if (!lives) count.* = 0;
        }
    }

    fn isAlive(pushed: *const Pushed, place: usize, time: f32) bool {
        const ring_ends = layout.ring_long * @sqrt(pushed.size[place] / gravity);
        const air_ends: f32 = if (pushed.air[place] > 0) layout.air_seconds else 0;
        return ageOf(pushed.began[place], time) < @max(ring_ends, air_ends);
    }

    fn ageOf(began: f32, time: f32) f32 {
        const age = time - began;
        return if (age < -period / 2) age + period else age;
    }

    /// Those that still do something, as shaders read them.
    pub fn describe(self: *const Pushes, out: []layout.Push, time: f32) []const layout.Push {
        var found: usize = 0;
        for (&self.trails, self.counts) |*pushed, count| for (0..count) |place| {
            if (!isAlive(pushed, place, time)) continue;
            out[found] = .{
                .place = .{ pushed.x[place], pushed.z[place] },
                .size = pushed.size[place],
                .depth = pushed.depth[place],
                .way = .{ pushed.way_x[place], pushed.way_z[place] },
                .air = pushed.air[place],
                .age = @max(0, ageOf(pushed.began[place], time)),
            };
            found += 1;
        };
        return out[0..found];
    }

    /// The last push of each trail that is not older than that.
    pub fn lasts(self: *const Pushes, time: f32, seconds: f32) Lasts {
        return .{ .pushes = self, .time = time, .seconds = seconds };
    }

    const Lasts = struct {
        pushes: *const Pushes,
        time: f32,
        seconds: f32,
        index: u32 = 0,

        pub fn next(self: *Lasts) ?struct { trail: u32, place: V2 } {
            while (self.index < most_trails) {
                const index = self.index;
                self.index += 1;
                const count = self.pushes.counts[index];
                if (count == 0) continue;
                const pushed = &self.pushes.trails[index];
                if (ageOf(pushed.began[count - 1], self.time) > self.seconds) continue;
                return .{ .trail = index, .place = .{ pushed.x[count - 1], pushed.z[count - 1] } };
            }
            return null;
        }
    };

    /// The size of the largest thing whose rings can be at the place.
    pub fn largestNear(self: *const Pushes, place: V2, time: f32) f32 {
        var largest: f32 = 0;
        var first: usize = 0;
        while (first < most_trails) : (first += together) {
            const near: [together]bool = self.reaching(first, place, time);
            for (near, first..) |is_near, index| {
                if (is_near and self.counts[index] > 0) largest = @max(largest, self.size[index]);
            }
        }
        return largest;
    }

    pub const Water = struct { height: f32 = 0, slope: V2 = @splat(0), rising: f32 = 0 };

    /// What all of them do to the water over a place.
    pub fn at(self: *const Pushes, rings: *const Rings, place: V2, time: f32) Water {
        var water: Water = .{};
        var first: usize = 0;
        while (first < @min(self.count, most_trails)) : (first += together) {
            const near: [together]bool = self.reaching(first, place, time);
            for (near, first..) |is_near, index| {
                if (is_near and self.counts[index] > 0) addTrail(&water, rings, &self.trails[index], place, time);
            }
        }
        const steepest = @as(f32, layout.wake_steep_percent) / 100;
        water.slope /= @splat(@sqrt(1 + math.dot(water.slope, water.slope) / (steepest * steepest)));
        return water;
    }

    /// Which of the next trails can have a ring at the place.
    fn reaching(self: *const Pushes, first: usize, place: V2, time: f32) Flags {
        const away_x = @as(Many, @splat(place[0])) - @as(Many, self.middle_x[first..][0..together].*);
        const away_z = @as(Many, @splat(place[1])) - @as(Many, self.middle_z[first..][0..together].*);
        const size: Many = self.size[first..][0..together].*;
        const reach = @as(Many, self.radius[first..][0..together].*) + reachOf(size, agesOf(self.began[first..][0..together].*, time));
        return away_x * away_x + away_z * away_z < reach * reach;
    }

    fn agesOf(began: Many, time: f32) Many {
        const since = @as(Many, @splat(time)) - began;
        const half: Many = @splat(-period / 2);
        return @select(f32, since < half, since + @as(Many, @splat(period)), since);
    }

    /// No ring is wider than this at that age.
    fn reachOf(size: Many, seconds: Many) Many {
        const growth = @as(f32, layout.ring_growth_percent) / 100 * @sqrt(@as(f32, gravity));
        const age = @max(seconds, @as(Many, @splat(0)));
        return size * @as(Many, @splat(layout.ring_begins)) + age * @sqrt(size) * @as(Many, @splat(growth));
    }

    fn addTrail(water: *Water, rings: *const Rings, pushed: *const Pushed, place: V2, time: f32) void {
        const away_x = @as(Many, @splat(place[0])) - @as(Many, pushed.x);
        const away_z = @as(Many, @splat(place[1])) - @as(Many, pushed.z);
        const ages = agesOf(pushed.began, time);
        const reach = reachOf(pushed.size, ages);
        const is_near: [together]bool = away_x * away_x + away_z * away_z < reach * reach;
        const x: [together]f32 = away_x;
        const z: [together]f32 = away_z;
        const seconds: [together]f32 = ages;
        for (is_near, x, z, seconds, pushed.depth, pushed.size) |is_there, along_x, along_z, age, depth, size| {
            if (is_there and depth != 0 and age >= 0) addRing(water, rings, .{ along_x, along_z }, age, depth, size);
        }
    }

    fn addRing(water: *Water, rings: *const Rings, away: V2, seconds: f32, depth: f32, size: f32) void {
        const pace = @sqrt(gravity / size);
        const time = seconds * pace;
        if (time >= layout.ring_long) return;

        const distance = math.length(away);
        const answer = rings.at(distance / size, time);
        const strong = depth * fading(time / layout.ring_long);
        water.height -= strong * answer.down;
        water.rising -= strong * answer.later * pace;
        water.slope -= away * @as(V2, @splat(strong * answer.outward / size / @max(distance, 1e-3)));
    }

    /// Nobody sees one end, because it is nearly flat by then and gets flat slowly.
    fn fading(part: f32) f32 {
        const late = math.clamp((part - 0.6) / 0.4, 0, 1);
        return 1 - late * late * (3 - 2 * late);
    }
};
