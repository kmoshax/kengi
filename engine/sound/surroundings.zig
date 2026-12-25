//! Asks the place around the ear what it answers, with rays that leave the ear and bounce (Schissler and Manocha 2018). At each place that
//! a ray hits, it is worked out how much a sound beside the ear would send back from there.
const std = @import("std");
const math = @import("math");
const bins = @import("answer.zig").bins;
const Echoes = @import("answer.zig").Echoes;
const stuffs = @import("stuffs.zig");
const units = @import("units.zig");
const Bands = units.Bands;
const World = @import("world.zig").World;
const V3 = math.V3;
const splat = math.splat;

/// Rays in one round, and in one step of it.
const rays = 48;
const rays_in_step = 4;
const most_bounces = 16;
/// Metres. What is farther away answers too quietly.
const reach = 250;
/// A place that is nearer than this would seem to answer without an end.
const nearest = 1;
/// The land beyond a level: from how far to how far it answers, how far a sound flies there until it meets something, all in metres. It
/// throws back some seventeen decibels more than real land would, because recordings of shots are pressed, and people know them like that.
const land = [2]f32{ 8, 330 };
const land_free = 120;
const land_throws_back = Bands{ 10, 6, 3 };
/// How much of what is known is replaced by a new round, while the ear stays about where it is.
const fresh = 0.3;
/// Metres after which nothing of what was known holds any more.
const elsewhere = 5;
/// Of what a wall throws back at once, this part comes like from a mirror. Those echoes are heard one by one.
pub const mirrored = 0.5;

/// A place that answers, and how much of it reaches the ear.
const Place = struct { at: V3, out: V3, left: f32 };

pub const Surroundings = struct {
    ear: V3 = @splat(std.math.inf(f32)),
    echoes: Echoes = .{},
    rounds: u32 = 0,

    seen: Echoes = .{},
    ray: usize = 0,
    /// Up to these seconds all rays of this round told everything.
    known_until: f32 = 0,
    /// All metres that rays of this round flew, what walls took on them, and the rays that flew away. Walls count as logarithms.
    flown: f32 = 0,
    taken: V3 = @splat(0),
    gone: f32 = 0,
    turned: f32 = 0,
    random: std.Random.DefaultPrng = .init(1),

    /// Some of the last places, for whoever asks how well another sound is heard in them.
    places: [128]?Place = @splat(null),
    next_place: usize = 0,
    next_asked: usize = 0,
    /// What a sound beside the ear brings into them, since the last round.
    here: f32 = 0,
    hits: usize = 0,

    /// Sends a few rays. Somewhere new it sends all of them. True when a round is over and `echoes` has changed.
    pub fn look(self: *Surroundings, world: World, ear: V3) bool {
        const is_new = !(math.length(ear - self.ear) < elsewhere);
        if (is_new) {
            self.* = .{ .ear = ear, .random = self.random };
            while (!self.step(world, ear)) {}
            return true;
        }
        if (!self.step(world, ear)) return false;
        self.ear = ear;
        return true;
    }

    fn step(self: *Surroundings, world: World, ear: V3) bool {
        if (self.ray == 0) {
            self.seen = .{};
            self.flown = 0;
            self.taken = @splat(0);
            self.gone = 0;
            self.known_until = units.seconds(units.rate / 100 * bins);
            self.turned = self.random.random().float(f32);
        }
        for (0..rays_in_step) |_| {
            self.known_until = @min(self.known_until, self.follow(world, ear, evenly(self.ray, self.turned)));
            self.ray += 1;
        }
        if (self.ray < rays) return false;

        self.ray = 0;
        self.takeRound(world, ear);
        return true;
    }

    fn takeRound(self: *Surroundings, world: World, ear: V3) void {
        goOnFading(&self.seen, self.known_until, self.fading());
        const share: f32 = if (self.rounds == 0) 1 else fresh;
        for (&self.echoes.energy, self.seen.energy) |*known, new| known.* = @as(V3, known.*) + (@as(V3, new) - @as(V3, known.*)) * splat(share);
        for (&self.echoes.toward, self.seen.toward) |*known, new| known.* += (new - known.*) * splat(share);
        self.rounds += 1;
        self.here = self.broughtInto(world, ear, self.places.len);
    }

    /// The part of the energy that is left after one bin (Eyring 1930). What flies away is lost like in a wall.
    fn fading(self: *const Surroundings) Bands {
        const metres = units.speed_of_sound / 100.0;
        const lost = (self.taken + splat(self.gone)) / splat(@max(1, self.flown));
        const air: V3 = units.airOver(metres);
        return @min(splat(0.999), @exp(-lost * splat(metres)) * air * air);
    }

    /// Follows one ray until it is gone. Gives the seconds up to which it told everything.
    fn follow(self: *Surroundings, world: World, ear: V3, first: V3) f32 {
        var from = ear;
        var way = first;
        var gone: f32 = 0;
        var left: V3 = @splat(4.0 / @as(f32, rays));
        for (0..most_bounces) |bounce| {
            const hit = world.hit(from, way, reach) orelse {
                self.hearLand(gone, first, left);
                self.gone += 1;
                return std.math.inf(f32);
            };
            gone += hit.distance;
            self.flown += hit.distance;
            const place = from + way * splat(hit.distance) + hit.out * splat(0.01);
            const back_again = splat(1) - @as(V3, stuffs.swallowed(hit.stuff));
            left *= back_again;
            self.taken -= @log(back_again);
            self.keep(.{ .at = place, .out = hit.out, .left = @reduce(.Add, left) });

            const back = backTo(.{ .at = place, .out = hit.out, .left = 1 }, ear);
            if (back > 0 and world.isFree(place, ear)) {
                const whole = gone + math.length(ear - place);
                const air: V3 = units.airOver(whole);
                const thrown_around: f32 = if (bounce == 0) 1 - mirrored else 1;
                self.seen.add(whole / units.speed_of_sound, left * air * air * splat(back * thrown_around), first);
            }
            way = thrown(hit.out, self.random.random());
            from = place;
        }
        return gone / units.speed_of_sound;
    }

    /// A level ends somewhere, but trees and houses go on behind it. They answer from every distance, and so for a long time.
    fn hearLand(self: *Surroundings, gone: f32, toward: V3, left: V3) void {
        const each = units.speed_of_sound / 100.0 / 2.0;
        var far: f32 = land[0];
        while (far < land[1]) : (far += each) {
            const whole = gone + 2 * far;
            const air: V3 = units.airOver(whole);
            const met = @exp(-far / land_free) * each / land_free;
            self.seen.add(whole / units.speed_of_sound, left * air * air * @as(V3, land_throws_back) * splat(met / (far * far)), toward);
        }
    }

    /// Every fifth, so that near and far places are among them.
    fn keep(self: *Surroundings, place: Place) void {
        self.hits += 1;
        if (self.hits % 5 != 0) return;
        self.places[self.next_place] = place;
        self.next_place = (self.next_place + 1) % self.places.len;
    }

    /// How much pressure a sound from elsewhere brings into this place, against one beside the ear. What goes on for long should not
    /// waver, so for that every place is asked.
    pub fn openTo(self: *Surroundings, world: World, from: V3, goes_on: bool) f32 {
        const there = self.broughtInto(world, from, if (goes_on) self.places.len else self.places.len / 4);
        return if (self.here > 0) @min(1, @sqrt(there / self.here)) else 0;
    }

    fn broughtInto(self: *Surroundings, world: World, from: V3, count: usize) f32 {
        var sum: f32 = 0;
        for (0..count) |_| {
            self.next_asked = (self.next_asked + 1) % self.places.len;
            const place = self.places[self.next_asked] orelse continue;
            const back = backTo(place, from);
            if (back > 0 and world.isFree(place.at, from)) sum += place.left * back;
        }
        return sum * @as(f32, @floatFromInt(self.places.len / count));
    }
};

/// Walls throw a sound to all sides (Lambert), so some of what is anywhere comes back from every place that sees it.
fn backTo(place: Place, from: V3) f32 {
    const way = from - place.at;
    const distance = @max(nearest, math.length(way));
    return math.dot(way, place.out) / (distance * distance * distance);
}

/// Rays end after some bounces, but hard rooms go on. From there on everything fades by `each` from one bin to the next, unless other rays
/// know of something louder.
fn goOnFading(echoes: *Echoes, until: f32, each: Bands) void {
    const end: usize = @min(bins, @as(usize, @intFromFloat(until * 100)));
    if (end >= bins or end < 4) return;
    const half = end / 2;
    const late: Bands = sumOf(echoes.energy[end - half ..][0..half]);

    for (0..3) |band| {
        const after_half = std.math.pow(f32, each[band], @floatFromInt(half));
        var now = late[band] * (1 - each[band]) / (1 - after_half) * after_half;
        for (echoes.energy[end..]) |*energy| {
            energy[band] = @max(energy[band], now);
            now *= each[band];
        }
    }
}

fn sumOf(energies: []const Bands) V3 {
    var sum: V3 = @splat(0);
    for (energies) |energy| sum += @as(V3, energy);
    return sum;
}

/// Directions with about the same space between them (a spiral of Fibonacci).
fn evenly(number: usize, turned: f32) V3 {
    const golden = 2.39996323;
    const height = 1 - 2 * (@as(f32, @floatFromInt(number)) + 0.5) / rays;
    const wide = @sqrt(1 - height * height);
    const angle = golden * @as(f32, @floatFromInt(number)) + turned * std.math.tau;
    return .{ wide * @cos(angle), height, wide * @sin(angle) };
}

/// Away from a wall, and more often straight out than along it.
fn thrown(out: V3, chance: std.Random) V3 {
    const height = 2 * chance.float(f32) - 1;
    const angle = std.math.tau * chance.float(f32);
    const wide = @sqrt(@max(0, 1 - height * height));
    const way = out + V3{ wide * @cos(angle), height, wide * @sin(angle) };
    return if (math.length(way) > 1e-3) math.normalize(way) else out;
}
