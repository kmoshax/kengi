//! Knows what goes on around the ear. It begins every sound once, however often a game says it, finds its ways through the world, and
//! tells the mixer. Its thread may take memory and wait.
const std = @import("std");
const math = @import("math");
const Around = @import("around.zig").Around;
const hot = @import("hot");
const flight = @import("flight.zig");
const Ear = @import("mixer.zig").Ear;
const Mixer = @import("mixer.zig").Mixer;
const Order = @import("mixer.zig").Order;
const most_voices = @import("mixer.zig").most_voices;
const Way = @import("mixer.zig").Way;
const Ways = @import("mixer.zig").Ways;
const Said = @import("share.zig").Said;
const max_said = @import("share.zig").max_said;
const max_sounds = @import("share.zig").max_sounds;
const Sound = @import("takes.zig").Sound;
const Take = @import("takes.zig").Take;
const units = @import("units.zig");
const V3 = math.V3;

/// What a game said while one picture was seen.
pub const Picture = struct {
    ear: Ear,
    /// In nanoseconds.
    at: i96,
    said_count: u32,
    said: [max_said]Said,
};

/// Whoever comes later than this in seconds has missed it. A connection that stops for a moment should not make a noise afterwards.
const latest = 0.25;
/// Two that began within this time are the same. A server may work out a moment one or two ticks later than the player did.
const same_moment = 0.045;
/// No sound that has an end is heard for longer than this, in seconds.
const longest = 15;
/// So many voices are kept free for what the next picture may bring. The quietest have to end for that.
const spare = 64;
/// Nobody hears what arrives with less pressure than this in the middle of noise: 30 dB.
const unnoticed = units.pressureOf(30);
/// So much of the difference is taken over each time that a sound is looked at again.
const follows = 0.15;
/// Nanoseconds after which the ways of a sound are looked for again.
const look_again = 60 * std.time.ns_per_ms;

/// Something that was said, and what became of it.
const Known = struct {
    said: Said,
    /// In nanoseconds, when it was said for the first time and for the last.
    first: i96,
    last: i96,
    /// Nothing once it is over, or had to make room.
    voice: ?u32,
    is_steady: bool,
    is_stopping: bool = false,

    take: Take,
    pressure: f32,
    /// Seconds from when it was said first until it is heard, and the part of its pressure that arrives.
    arrives: f32,
    arriving: f32,

    /// Where it seems to be, and how it is heard from there.
    from: V3,
    ways: Ways,
    open: f32,
    looked: i96,

    fn isSame(self: *const Known, said: Said) bool {
        return self.said.painter == said.painter and self.said.sound == said.sound and @abs(self.said.began - said.began) < same_moment;
    }

    /// The pressure that reaches the ear at this moment.
    fn heardAt(self: *const Known, now: i96) f32 {
        const heard = secondsBetween(self.first, now) - self.arrives;
        const place: usize = @intFromFloat(@max(0, heard) * units.rate / units.block);
        const highest = if (place < self.take.course.len) self.take.course[place] else 0;
        return highest * self.pressure * self.arriving;
    }
};

pub const Stage = struct {
    sounds: *const [max_sounds]Sound,
    mixer: *Mixer,
    around: *Around,
    ear: Ear = .{},
    known: [512]?Known = @splat(null),
    /// Voices that something in `known` still has. The mixer may be done with one before its owner has noticed.
    is_held: [most_voices]bool = @splat(false),
    /// So that nobody hears the same take twice in a row.
    turn: u32 = 0,

    begun: u32 = 0,
    /// Those for which there was no voice.
    lost: u32 = 0,
    /// Those that were still heard long after their end.
    endless: u32 = 0,

    pub const show = hot.function("Stage.show", showNow);

    fn showNow(self: *Stage, picture: *const Picture) void {
        self.ear = picture.ear;
        _ = self.tell(.{ .ear = picture.ear });
        if (self.around.stand(picture.ear.at, picture.at)) |answer| {
            if (!self.tell(.{ .answer = answer })) self.around.takeBack();
        }
        for (picture.said[0..picture.said_count]) |said| self.hear(said, picture.at);
        self.lookAgain(picture.at);
        self.forget(picture.at);
        self.makeRoom(picture.at);
    }

    fn hear(self: *Stage, said: Said, now: i96) void {
        if (said.sound >= self.sounds.len) return;
        for (&self.known) |*place| {
            const known = if (place.*) |*known| known else continue;
            if (known.isSame(said)) return self.follow(known, said, now);
        }
        if (said.age < latest) self.begin(said, now);
    }

    fn begin(self: *Stage, said: Said, now: i96) void {
        const sound = &self.sounds[said.sound];
        const take = sound.take(self.turn) orelse return;
        const heard = self.heardOf(said) orelse return;
        const pressure = units.pressureOf(sound.loudness + said.louder) * heard.louder;
        if (said.where != .head and !sound.is_steady and pressure < unnoticed * math.length(heard.from - self.ear.at)) return;
        const place = for (&self.known) |*place| {
            if (place.* == null) break place;
        } else return;
        const voice = self.freeVoice() orelse {
            self.lost += 1;
            return;
        };

        var ways: Ways = @splat(.{});
        ways[0] = .{ .key = Way.in_head, .left = @splat(1) };
        var open: f32 = 0;
        if (said.where != .head) {
            const spot = self.around.hear(heard.from, null);
            ways = spot.ways;
            open = spot.open;
        }
        const arrives = self.arrivalOf(&ways);
        self.mixer.free[voice].store(false, .release);
        const is_told = self.tell(.{ .begin = .{
            .voice = voice,
            .take = take,
            .is_steady = sound.is_steady,
            .pressure = pressure,
            .faster = said.faster,
            .ways = ways,
            .open = open,
            .said = now,
            .age = said.age - heard.after,
            .arrives = arrives,
        } });
        if (!is_told) return self.mixer.free[voice].store(true, .release);

        place.* = .{
            .said = said,
            .first = now,
            .last = now,
            .voice = voice,
            .is_steady = sound.is_steady,
            .take = take,
            .pressure = pressure,
            .arrives = @max(0, arrives + heard.after - said.age),
            .arriving = self.arrivingOf(&ways),
            .from = heard.from,
            .ways = ways,
            .open = open,
            .looked = now,
        };
        self.is_held[voice] = true;
        self.turn +%= 1;
        self.begun += 1;
    }

    /// Whoever moves is heard from where it is now.
    fn follow(self: *Stage, known: *Known, said: Said, now: i96) void {
        const has_changed = !std.meta.eql(known.said.from, said.from) or known.said.louder != said.louder or known.said.faster != said.faster;
        const goes_on = known.is_steady and known.is_stopping;
        known.last = now;
        const voice = known.voice orelse return;
        if (said.where == .way or !has_changed and !goes_on) return;

        known.said = said;
        known.pressure = units.pressureOf(self.sounds[said.sound].loudness + said.louder);
        if (said.where == .place) self.look(known, said.from, now);
        const is_told = self.tell(.{ .move = .{ .voice = voice, .pressure = known.pressure, .faster = said.faster, .goes_on = goes_on, .ways = known.ways, .open = known.open } });
        if (is_told and goes_on) known.is_stopping = false;
    }

    /// What is over, once nobody can say it again, and what has no end but is said no more.
    fn forget(self: *Stage, now: i96) void {
        for (&self.known) |*place| {
            const known = if (place.*) |*known| known else continue;
            const seconds = secondsBetween(known.first, now);
            if (known.voice) |voice| {
                if (known.is_steady and known.last != now) self.stop(known);
                const is_over = self.mixer.free[voice].load(.acquire);
                const is_endless = !is_over and !known.is_steady and seconds > longest;
                if (is_endless) self.endless += 1;
                if (is_over or is_endless) {
                    known.voice = null;
                    self.is_held[voice] = false;
                }
            }

            const can_come_again = !known.is_steady and seconds < 2 * latest;
            if (known.voice == null and !can_come_again) place.* = null;
        }
    }

    /// Stops what is least noticed.
    fn makeRoom(self: *Stage, now: i96) void {
        var free: u32 = most_voices;
        for (&self.known) |*place| {
            const known = if (place.*) |*known| known else continue;
            if (known.voice != null and !known.is_stopping) free -= 1;
        }

        while (free < spare) : (free += 1) self.stop(self.quietest(now) orelse return);
    }

    fn quietest(self: *Stage, now: i96) ?*Known {
        var least = std.math.inf(f32);
        var found: ?*Known = null;
        for (&self.known) |*place| {
            const known = if (place.*) |*known| known else continue;
            if (known.voice == null or known.is_stopping or known.is_steady) continue;
            const heard = known.heardAt(now);
            if (heard >= least) continue;
            least = heard;
            found = known;
        }
        return found;
    }

    fn stop(self: *Stage, known: *Known) void {
        if (!known.is_stopping) known.is_stopping = self.tell(.{ .stop = known.voice.? });
    }

    fn freeVoice(self: *const Stage) ?u32 {
        for (&self.mixer.free, self.is_held, 0..) |*free, is_held, voice| {
            if (!is_held and free.load(.acquire)) return @intCast(voice);
        }
        return null;
    }

    fn heardOf(self: *const Stage, said: Said) ?flight.Heard {
        return switch (said.where) {
            .place, .head => .{ .from = said.from, .after = 0, .louder = 1 },
            .way => flight.heardFrom(self.ear.at, said.from, said.to, said.speed),
        };
    }

    /// Finds the ways of what still sounds again, because the ear walks and doors open.
    fn lookAgain(self: *Stage, now: i96) void {
        for (&self.known) |*place| {
            const known = if (place.*) |*known| known else continue;
            const voice = known.voice orelse continue;
            if (known.said.where == .head or now - known.looked < look_again) continue;
            if (!known.is_steady and known.heardAt(now) < unnoticed) continue;
            self.look(known, known.from, now);
            _ = self.tell(.{ .move = .{ .voice = voice, .pressure = known.pressure, .faster = known.said.faster, .goes_on = false, .ways = known.ways, .open = known.open } });
        }
    }

    fn look(self: *Stage, known: *Known, from: V3, now: i96) void {
        const spot = self.around.hear(from, &known.ways);
        known.from = from;
        known.looked = now;
        known.ways = spot.ways;
        known.open += (spot.open - known.open) * follows;
        known.arriving = self.arrivingOf(&known.ways);
    }

    /// Seconds on the shortest way.
    fn arrivalOf(self: *const Stage, ways: *const Ways) f32 {
        var soonest: f32 = std.math.inf(f32);
        for (ways) |way| {
            if (way.key != 0) soonest = @min(soonest, way.length(self.ear.at) / units.speed_of_sound);
        }
        return soonest;
    }

    /// The part of the pressure 1 m away that the loudest way brings.
    fn arrivingOf(self: *const Stage, ways: *const Ways) f32 {
        var most: f32 = 0;
        for (ways) |way| most = @max(most, @reduce(.Max, @as(V3, way.loudness(self.ear.at))));
        return most;
    }

    /// False when nobody mixes at the moment. What matters is said again in the next picture.
    fn tell(self: *Stage, order: Order) bool {
        const place = self.mixer.orders.free() orelse return false;
        place.* = order;
        self.mixer.orders.put();
        return true;
    }
};

fn secondsBetween(from: i96, to: i96) f32 {
    return @floatCast(@as(f64, @floatFromInt(to - from)) / std.time.ns_per_s);
}
