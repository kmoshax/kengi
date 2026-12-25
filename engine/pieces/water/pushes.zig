//! Whatever moves in water pushes it aside, again and again. The height at a place is the sum of the rings that are there now, so whoever
//! knows the pushes knows it for every moment, and nothing has to be worked out step by step. Out of many pushes in a row comes the wake
//! of a ship, also of one that turns.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const Rings = @import("rings.zig").Rings;
const period = @import("waves.zig").period;
const V2 = math.V2;

const most = layout.most_pushes;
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

/// The last ones, round and round.
pub const Pushes = extern struct {
    x: [most]f32,
    z: [most]f32,
    size: [most]f32,
    depth: [most]f32,
    way: [most][2]f32,
    air: [most]f32,
    /// When it was, in seconds of the period.
    began: [most]f32,
    /// How many there were since the match began, and how many of those are over.
    count: u32,
    over: u32,

    pub fn clear(self: *Pushes) void {
        self.depth = @splat(0);
        self.count = 0;
        self.over = 0;
    }

    pub fn add(self: *Pushes, push: Push, time: f32) void {
        while (self.over < self.count and !self.isAlive(self.over % most, time)) self.over += 1;

        const index = self.count % most;
        self.x[index] = push.place[0];
        self.z[index] = push.place[1];
        self.size[index] = push.size;
        self.depth[index] = push.depth;
        self.way[index] = push.way;
        self.air[index] = push.air;
        self.began[index] = time;
        self.count += 1;
        self.over = @max(self.over, self.count -| most);
    }

    fn isAlive(self: *const Pushes, index: usize, time: f32) bool {
        const ring_ends = layout.ring_long * @sqrt(self.size[index] / gravity);
        const air_ends: f32 = if (self.air[index] > 0) layout.air_seconds else 0;
        return ageOf(self.began[index], time) < @max(ring_ends, air_ends);
    }

    fn ageOf(began: f32, time: f32) f32 {
        const age = time - began;
        return if (age < -period / 2) age + period else age;
    }

    pub const Water = struct { height: f32 = 0, slope: V2 = @splat(0), rising: f32 = 0 };

    /// Those that still do something, as shaders read them.
    pub fn describe(self: *const Pushes, out: []layout.Push, time: f32) []const layout.Push {
        var count: usize = 0;
        for (self.over..self.count) |number| {
            const index = number % most;
            if (!self.isAlive(index, time)) continue;
            out[count] = .{
                .place = .{ self.x[index], self.z[index] },
                .size = self.size[index],
                .depth = self.depth[index],
                .way = self.way[index],
                .air = self.air[index],
                .age = @max(0, ageOf(self.began[index], time)),
            };
            count += 1;
        }
        return out[0..count];
    }

    /// What all of them do to the water over a place.
    pub fn at(self: *const Pushes, rings: *const Rings, place: V2, time: f32) Water {
        const wide = 8;
        const Many = @Vector(wide, f32);
        const half: Many = @splat(-period / 2);

        var water: Water = .{};
        var number = self.over - self.over % wide;
        while (number < self.count) : (number += wide) {
            const first = number % most;
            const away_x = @as(Many, @splat(place[0])) - @as(Many, self.x[first..][0..wide].*);
            const away_z = @as(Many, @splat(place[1])) - @as(Many, self.z[first..][0..wide].*);
            const size: Many = self.size[first..][0..wide].*;
            const since = @as(Many, @splat(time)) - @as(Many, self.began[first..][0..wide].*);
            const seconds = @select(f32, since < half, since + @as(Many, @splat(period)), since);

            // No ring is wider than this at that age.
            const reach = size * @as(Many, @splat(layout.ring_begins)) + seconds * @sqrt(size) * @as(Many, @splat(growth));
            const is_near = away_x * away_x + away_z * away_z < reach * reach;
            const is_there = seconds >= @as(Many, @splat(0));
            const arrives: [wide]bool = @select(bool, is_there, is_near, @as(@Vector(wide, bool), @splat(false)));
            const x: [wide]f32 = away_x;
            const z: [wide]f32 = away_z;
            const ages: [wide]f32 = seconds;
            for (arrives, x, z, ages, first..) |does, along_x, along_z, age, index| {
                if (does) self.addRing(&water, rings, index, .{ along_x, along_z }, age);
            }
        }
        const steepest = @as(f32, layout.wake_steep_percent) / 100;
        water.slope /= @splat(@sqrt(1 + math.dot(water.slope, water.slope) / (steepest * steepest)));
        return water;
    }

    /// Metres that a ring of size 1 gets wider in each second.
    const growth = @as(f32, layout.ring_growth_percent) / 100 * @sqrt(@as(f32, gravity));

    fn addRing(self: *const Pushes, water: *Water, rings: *const Rings, index: usize, away: V2, seconds: f32) void {
        const depth = self.depth[index];
        const size = self.size[index];
        const pace = @sqrt(gravity / size);
        const time = seconds * pace;
        if (depth == 0 or time >= layout.ring_long) return;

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
