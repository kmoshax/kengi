//! How everything sounds from where the ear is now: what the place answers, and the ways of each sound.
const std = @import("std");
const math = @import("math");
const hot = @import("hot");
const answer = @import("answer.zig");
const Echoes = answer.Echoes;
const Finder = @import("ways.zig").Finder;
const Room = @import("room.zig").Room;
const Surroundings = @import("surroundings.zig").Surroundings;
const units = @import("units.zig");
const Way = @import("mixer.zig").Way;
const Ways = @import("mixer.zig").Ways;
const World = @import("world.zig").World;
const V3 = math.V3;

/// Nanoseconds between two steps of looking around.
const step_time = std.time.ns_per_s / 15;
/// What was found for one place is good for others beside it for so long. When no way around a corner was found, the search goes on
/// sooner.
const good_for = std.time.ns_per_s;
const good_for_if_lost = std.time.ns_per_s / 10;

/// So many places can be looked at thoroughly in a second, and so many at once after a rest. The others ask what is known about their
/// neighbours.
const searches_in_second = 40;
const most_searches = 12;
/// Something that is heard already can wait until so many are left.
const for_new_ones = 6;

/// How a sound from one place is heard.
pub const Spot = struct {
    from: V3,
    ways: Ways,
    /// The part of its pressure that goes into the place around the ear.
    open: f32,

    ear: V3,
    at: i96,

    fn isGoodFor(self: *const Spot, from: V3, ear: V3, now: i96) bool {
        const near = math.clamp(0.02 * math.length(from - ear), 0.02, 0.5);
        const is_lost = self.ways[0].key == Way.behind_walls and self.ways[1].key == 0;
        const is_new = now - self.at < @as(i96, if (is_lost) good_for_if_lost else good_for);
        return is_new and math.length(from - self.from) <= near and math.length(ear - self.ear) <= near;
    }
};

pub const Around = struct {
    finder: Finder,
    room: *Room,
    noise: answer.Noise,
    surroundings: Surroundings = .{},

    ear: V3 = @splat(0),
    now: i96 = 0,
    looked: ?i96 = null,
    /// What the last answer was made of, and its number in the room.
    made: Echoes = .{},
    number: u32 = 0,

    spots: [96]?Spot = @splat(null),
    next_spot: usize = 0,
    searches: f32 = most_searches,

    /// It must stay where it is.
    pub const start = hot.function("Around.start", startNow);

    fn startNow(self: *Around, world: World, room: *Room) void {
        self.* = .{ .finder = .{ .world = world }, .room = room, .noise = undefined };
        self.noise.fill();
    }

    /// Gives the number of a new answer when the place sounds different from now on.
    pub fn stand(self: *Around, ear: V3, now: i96) ?u32 {
        const passed: f32 = @floatFromInt(@max(0, now - self.now));
        self.searches = @min(most_searches, self.searches + passed / std.time.ns_per_s * searches_in_second);
        self.ear = ear;
        self.now = now;
        self.finder.stand(ear);
        if (self.looked) |looked| if (now - looked < step_time) return null;
        self.looked = now;
        _ = self.surroundings.look(self.finder.world, ear);

        const is_taken_over = self.room.heard.load(.acquire) == self.number;
        if (!is_taken_over or !isDifferent(&self.surroundings.echoes, &self.made)) return null;
        self.made = self.surroundings.echoes;
        self.number = 1 - self.number;
        self.room.answers[self.number].make(&self.made, &self.noise);
        return self.number;
    }

    /// For an answer that nobody could be told of. It is made again the next time.
    pub fn takeBack(self: *Around) void {
        self.number = 1 - self.number;
        self.made = .{};
    }

    /// `before` is what was found for the same sound last time, if anything was.
    pub fn hear(self: *Around, from: V3, before: ?*const Ways) Spot {
        var nearest: ?*const Spot = null;
        for (&self.spots) |*place| {
            const spot = if (place.*) |*known| known else continue;
            if (!spot.isGoodFor(from, self.ear, self.now)) {
                const is_nearer = if (nearest) |other| math.length(spot.from - from) < math.length(other.from - from) else true;
                if (is_nearer) nearest = spot;
                continue;
            }
            var same = spot.*;
            same.ways[0].from = from;
            return same;
        }
        const is_in_hurry = nearest != null and self.searches < @as(f32, if (before == null) 1 else for_new_ones);
        if (!is_in_hurry) self.searches -= 1;

        // Whatever is nearby is probably heard around the same corner.
        const known = before orelse if (nearest) |other| &other.ways else &@as(Ways, @splat(.{}));
        const spot: Spot = .{
            .from = from,
            .ways = self.finder.waysFrom(from, known, is_in_hurry),
            .open = if (is_in_hurry) nearest.?.open else self.surroundings.openTo(self.finder.world, from, before != null),
            .ear = self.ear,
            .at = self.now,
        };
        self.spots[self.next_spot] = spot;
        self.next_spot = (self.next_spot + 1) % self.spots.len;
        return spot;
    }
};

/// Whether somebody would hear it: more than 1.5 decibels in one stretch of time. Each stretch is twice as long as the one before.
fn isDifferent(new: *const Echoes, old: *const Echoes) bool {
    const least = @max(new.whole(), old.whole()) * 1e-4;
    var from: usize = 0;
    var until: usize = 2;
    while (from < answer.bins) {
        const here: units.Bands = sumOf(new, from, until);
        const there: units.Bands = sumOf(old, from, until);
        for (0..3) |band| {
            const louder = 10 * @log10((here[band] + least) / (there[band] + least));
            if (@abs(louder) > 1.5) return true;
        }
        from = until;
        until = @min(answer.bins, until * 2);
    }
    return false;
}

fn sumOf(echoes: *const Echoes, from: usize, until: usize) V3 {
    var sum: V3 = @splat(1e-12);
    for (echoes.energy[from..until]) |energy| sum += @as(V3, energy);
    return sum;
}
