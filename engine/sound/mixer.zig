//! Mixes everything that is heard, block by block, on a thread of its own. It takes no memory, waits for nobody and reads no files.
//! What it is told comes through a ring.
const builtin = @import("builtin");
const std = @import("std");
const math = @import("math");
const head = @import("head.zig");
const hot = @import("hot");
const lanes = @import("lanes.zig");
const Ring = @import("ring.zig").Ring;
const Room = @import("room.zig").Room;
const Take = @import("takes.zig").Take;
const units = @import("units.zig");
const Window = @import("window.zig").Window;
const block = units.block;
const Bands = units.Bands;
const V3 = math.V3;

pub const most_voices = 192;
pub const most_ways = 8;
/// More are never mixed at once. The quietest are left out.
const most_ways_mixed = 64;
/// What is this much quieter than the loudest way is heard without the outer ear.
const needs_detail = 0.05;
/// What a speaker would play more quietly than this is not mixed.
const unheard = units.fromDecibels(-70);
/// Nothing gets louder when it is nearer than this.
const nearest = 0.3;
/// A way that became this much longer at once is another way.
const longest_jump = 3.0 / units.speed_of_sound * units.rate;
/// Seconds that something without an end takes to begin and to stop. Everything else stops within one block.
const steady_fade = 0.25;

/// One way of a sound to the ear.
pub const Way = struct {
    /// Tells one way from another. 0 means there is none.
    key: u32 = 0,
    /// It seems to come from here, and has gone some metres before.
    from: V3 = @splat(0),
    before: f32 = 0,
    /// What walls and air have left of it, without what the distance takes.
    left: Bands = @splat(0),

    /// In the middle of the head, as loud as 1 m away.
    pub const in_head: u32 = std.math.maxInt(u32);
    /// Straight, but through something.
    pub const behind_walls: u32 = 3;

    /// Metres to the ear.
    pub fn length(self: Way, ear: V3) f32 {
        return if (self.key == in_head) 0 else math.length(self.from - ear) + self.before;
    }

    /// The part of the pressure 1 m away that arrives.
    pub fn loudness(self: Way, ear: V3) Bands {
        if (self.key == 0) return @splat(0);
        if (self.key == in_head) return self.left;
        return @as(V3, self.left) / math.splat(@max(self.length(ear), nearest));
    }
};
pub const Ways = [most_ways]Way;

pub const Ear = struct {
    at: V3 = @splat(0),
    yaw: f32 = 0,
    pitch: f32 = 0,

    fn right(self: Ear) V3 {
        return .{ @cos(self.yaw), 0, -@sin(self.yaw) };
    }
};

pub const Order = union(enum) {
    ear: Ear,
    begin: Begin,
    /// Whoever moves, or whose way to the ear changes. `goes_on` takes back a `stop`.
    move: struct { voice: u32, pressure: f32, faster: f32, goes_on: bool, ways: Ways, open: f32 },
    /// The place answers in another way from now on.
    answer: u32,
    stop: u32,
};

pub const Begin = struct {
    voice: u32,
    take: Take,
    is_steady: bool,
    /// 1 m away.
    pressure: f32,
    faster: f32,
    ways: Ways,
    /// The part of the pressure that goes into the place around the ear.
    open: f32,
    /// When this was said, in nanoseconds, and how many seconds ago it had begun then. That may still be to come.
    said: i96,
    age: f32,
    /// Seconds that the shortest way takes. Nobody misses the beginning, even if it was said later than that.
    arrives: f32,
};

/// Eight samples are read at once, and that only works as long as they lie about as close as they will be heard.
fn readable(faster: f32) f32 {
    return std.math.clamp(faster, 0.7, 1.3);
}

/// One way as it was at the end of the last block.
const WayNow = struct {
    key: u32 = 0,
    moment: lanes.Moment = undefined,
    memory: lanes.Memory = .{},
    /// Otherwise it begins from silence.
    is_heard: bool = false,
};

const Voice = struct {
    take: Take,
    is_steady: bool,
    pressure: f32,
    /// Samples since it began, and how many of them each block takes, now and soon.
    age: f64,
    faster: f32,
    faster_soon: f32,
    ways: Ways,
    open: f32,
    /// Samples after which the place around the ear has it, and the pressure that it was given at the end of the last block.
    arrives: f32,
    given: f32 = 0,
    now: [most_ways]WayNow = @splat(.{}),
    /// From 0 to 1, for what has no end.
    here: f32,
    stops: bool = false,

    /// After the last way has brought its last sample.
    fn isOver(self: *const Voice) bool {
        if (self.is_steady or self.stops) return self.stops and self.here == 0;
        var longest = self.arrives;
        for (self.now) |now| {
            if (now.key != 0) longest = @max(longest, now.moment.delay);
        }
        return self.age > @as(f64, longest) + @as(f64, @floatFromInt(self.take.length() + 2 * block));
    }

    /// The highest pressure that arrives in this block, against what is loud everywhere in it.
    fn course(self: *const Voice, delay: f32) f32 {
        const steady_course = 4;
        if (self.is_steady) return steady_course;

        const first = @floor((self.age - delay) / block);
        return @max(self.courseIn(first), self.courseIn(first + 1), self.courseIn(first + 2));
    }

    fn beginsNow(self: *const Voice, delay: f32) bool {
        const first = @floor((self.age - delay) / block);
        const before = self.courseIn(first - 1);
        return !self.is_steady and @max(self.courseIn(first), self.courseIn(first + 1)) > beginning * before;
    }

    /// The highest pressure in one block of the take.
    fn courseIn(self: *const Voice, place: f64) f32 {
        const is_in = place >= 0 and place < @as(f64, @floatFromInt(self.take.course.len));
        return if (is_in) self.take.course[@intFromFloat(place)] else 0;
    }
};

/// How much louder than the block before one has to be to count as a beginning.
const beginning = 1.5;

/// A way that is mixed in this block, and the highest pressure that it brings.
const Chosen = struct { voice: u32, way: u32, to: lanes.Moment, pressure: f32 };

pub const Mixer = struct {
    orders: Ring(Order, 1024) = .{},
    /// Which voices are free. The mixer sets one when it is over, and whoever gives the orders clears it.
    free: [most_voices]std.atomic.Value(bool) = @splat(.init(true)),

    ear: Ear = .{},
    voices: [most_voices]?Voice = @splat(null),
    chosen: [most_voices * most_ways]Chosen = undefined,
    window: Window = .{},
    room: *Room,

    /// Blocks mixed, ways in all of them, and the most ways in one.
    blocks: u64 = 0,
    all_ways: u64 = 0,
    most: usize = 0,
    /// The highest pressure that a way brought in the last block.
    loudest: f32 = 0,
    /// Whether something gets loud at once in this block, for whoever looks for clicks.
    has_beginning: bool = false,

    /// `now` is in nanoseconds.
    pub const mix = hot.function("Mixer.mix", mixNow);

    fn mixNow(self: *Mixer, now: i96, out: *[block][2]f32) void {
        forgetTinyNumbers();
        while (self.orders.oldest()) |order| {
            self.obey(order.*, now);
            self.orders.take();
        }

        var both: lanes.Both = @splat(@splat(0));
        const chosen = self.choose();
        var number: usize = 0;
        while (number < chosen.len) : (number += lanes.wide) self.mixEight(chosen[number..@min(number + lanes.wide, chosen.len)], &both);
        var answers: lanes.Both = @splat(@splat(0));
        self.answer(&answers);
        self.window.pass(&both, &answers, out);

        self.goOn();
        self.blocks += 1;
        self.all_ways += chosen.len;
        self.most = @max(self.most, chosen.len);
    }

    /// What the place around the ear sends back of everything.
    fn answer(self: *Mixer, both: *lanes.Both) void {
        const least = unheard / self.window.louder();
        var all: [block]f32 = @splat(0);
        for (&self.voices) |*place| {
            const voice = if (place.*) |*known| known else continue;
            const wanted = voice.pressure * voice.here * voice.open;
            const is_heard = wanted * voice.course(voice.arrives) > least;
            const from = voice.given;
            voice.given = if (is_heard) wanted else 0;
            if (from == 0 and !is_heard) continue;

            // What begins just now has its own beginning.
            const first = if (from == 0 and voice.age <= voice.arrives + block) wanted else from;
            lanes.addPlain(voice.take, voice.is_steady, voice.age - voice.arrives, voice.faster, .{ first, voice.given }, &all);
        }
        self.room.mix(&all, self.ear.right(), both);
    }

    fn goOn(self: *Mixer) void {
        for (&self.voices, &self.free) |*place, *free| {
            const voice = if (place.*) |*known| known else continue;
            voice.age += block * @as(f64, voice.faster);
            // Pictures come more seldom than blocks, and nobody should hear them as steps.
            voice.faster += (voice.faster_soon - voice.faster) * 0.1;
            if (!voice.isOver()) continue;
            place.* = null;
            free.store(true, .release);
        }
    }

    fn obey(self: *Mixer, order: Order, now: i96) void {
        switch (order) {
            .ear => |ear| self.ear = ear,
            .begin => |wanted| self.begin(wanted, now),
            .move => |move| if (self.voices[move.voice]) |*voice| {
                voice.pressure = move.pressure;
                voice.faster_soon = readable(move.faster);
                voice.ways = move.ways;
                voice.open = move.open;
                if (move.goes_on) voice.stops = false;
            },
            .answer => |number| self.room.wanted = number,
            .stop => |number| if (self.voices[number]) |*voice| {
                voice.stops = true;
            },
        }
    }

    fn begin(self: *Mixer, wanted: Begin, now: i96) void {
        const waited: f32 = @floatCast(@as(f64, @floatFromInt(now - wanted.said)) / std.time.ns_per_s);
        self.voices[wanted.voice] = .{
            .take = wanted.take,
            .is_steady = wanted.is_steady,
            .pressure = wanted.pressure,
            .age = @min(wanted.age + waited, wanted.arrives) * units.rate,
            .faster = readable(wanted.faster),
            .faster_soon = readable(wanted.faster),
            .ways = wanted.ways,
            .open = wanted.open,
            .arrives = wanted.arrives * units.rate,
            .here = if (wanted.is_steady) 0 else 1,
        };
    }

    /// Only what somebody would notice.
    fn choose(self: *Mixer) []Chosen {
        var least = unheard / self.window.louder();
        var count: usize = 0;
        var loudest: f32 = 0;
        self.has_beginning = false;
        for (&self.voices, 0..) |*place, number| {
            const voice = if (place.*) |*known| known else continue;
            const fade: f32 = if (voice.is_steady) units.seconds(block) / steady_fade else 1;
            voice.here = math.approach(voice.here, if (voice.stops) 0 else 1, fade);

            for (&voice.ways, &voice.now, 0..) |way, *now, which| {
                const aim: Aim = .init(voice, way, self.ear);
                const pressure = voice.course(aim.delay) * largest(aim.loud);
                loudest = @max(loudest, pressure);
                if (pressure < least and !now.is_heard) {
                    now.key = way.key;
                    now.moment.delay = aim.delay;
                    continue;
                }
                self.chosen[count] = .{ .voice = @intCast(number), .way = @intCast(which), .to = self.next(voice, way, now, aim, pressure), .pressure = pressure };
                self.has_beginning = self.has_beginning or voice.beginsNow(aim.delay);
                count += 1;
            }
        }

        self.loudest = loudest;

        var all = self.keepLouder(self.chosen[0..count], least);
        while (all.len > most_ways_mixed and !areEnding(all)) {
            least *= 1.5;
            all = self.keepLouder(all, least);
        }
        return all;
    }

    /// Whatever was heard until now gets one more block to fade out.
    fn keepLouder(self: *Mixer, all: []Chosen, least: f32) []Chosen {
        var count: usize = 0;
        for (all) |one| {
            const now = &self.voices[one.voice].?.now[one.way];
            all[count] = one;
            if (one.pressure < least) {
                if (!now.is_heard) continue;
                all[count].to.loud = @splat(0);
            }
            count += 1;
        }
        return all[0..count];
    }

    /// How this way will be at the end of the block.
    fn next(self: *const Mixer, voice: *const Voice, way: Way, now: *WayNow, aim: Aim, pressure: f32) lanes.Moment {
        const is_same = way.key != 0 and way.key == now.key and @abs(aim.delay - now.moment.delay) < longest_jump;
        if (now.is_heard and !is_same) {
            var silent = now.moment;
            silent.loud = @splat(0);
            return silent;
        }

        const has_detail = way.key != Way.in_head and pressure >= self.loudest * needs_detail;
        var to: lanes.Moment = .{ .delay = aim.delay, .loud = aim.loud, .hearing = self.hear(way), .detail = if (has_detail) 1 else 0 };
        if (now.is_heard) {
            // The ear is told where it is in every picture, but a block is shorter. Without this, each step would be heard.
            to.delay = now.moment.delay + (aim.delay - now.moment.delay) * 0.25;
            return to;
        }

        now.* = .{ .key = way.key, .moment = to };
        const has_begun = voice.is_steady or voice.age > aim.delay + block;
        if (has_begun) now.moment.loud = @splat(0);
        return to;
    }

    fn hear(self: *const Mixer, way: Way) head.Hearing {
        if (way.key == Way.in_head) return .inside;
        const toward = math.normalize(way.from - self.ear.at);
        const forward = math.aim(self.ear.yaw, self.ear.pitch);
        const right = self.ear.right();
        return head.hear(.{ math.dot(toward, right), math.dot(toward, math.cross(right, forward)), math.dot(toward, forward) });
    }

    fn mixEight(self: *Mixer, eight: []const Chosen, both: *lanes.Both) void {
        var list: [lanes.wide]lanes.Lane = undefined;
        for (eight, list[0..eight.len]) |one, *lane| {
            const voice = &self.voices[one.voice].?;
            const now = &voice.now[one.way];
            lane.* = .{ .take = voice.take, .is_steady = voice.is_steady, .age = voice.age, .faster = voice.faster, .from = now.moment, .to = one.to, .memory = &now.memory };
        }
        lanes.mix(list[0..eight.len], both);

        for (eight) |one| {
            const now = &self.voices[one.voice].?.now[one.way];
            now.moment = one.to;
            now.is_heard = largest(one.to.loud) > 0;
        }
    }
};

/// How late and how loud a way is now, before anything smooths it.
const Aim = struct {
    delay: f32,
    loud: Bands,

    fn init(voice: *const Voice, way: Way, ear: Ear) Aim {
        return .{
            .delay = if (way.key == 0) 0 else way.length(ear.at) / units.speed_of_sound * units.rate,
            .loud = @as(V3, way.loudness(ear.at)) * math.splat(voice.pressure * voice.here),
        };
    }
};

/// A filter that rings out counts with numbers so small that a CPU takes a hundred times longer for them. Now they are 0.
fn forgetTinyNumbers() void {
    if (builtin.cpu.arch != .x86_64) return;
    const flush_and_ignore = 0x8040;
    var control: u32 = undefined;
    asm volatile ("stmxcsr (%%rax)"
        :
        : [_] "{rax}" (&control),
        : .{ .memory = true });
    control |= flush_and_ignore;
    asm volatile ("ldmxcsr (%%rax)"
        :
        : [_] "{rax}" (&control),
        : .{ .memory = true });
}

/// Whether nothing is left that could be left out.
fn areEnding(all: []const Chosen) bool {
    for (all) |one| if (largest(one.to.loud) > 0) return false;
    return true;
}

fn largest(bands: Bands) f32 {
    return @reduce(.Max, @as(V3, bands));
}
