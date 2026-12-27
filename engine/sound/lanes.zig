//! Reads sounds where they are and brings them to both ears. Eight at a time, because a CPU counts eight numbers as fast as one.
const std = @import("std");
const head = @import("head.zig");
const Shadow = head.Shadow;
const margin = @import("takes.zig").margin;
const Take = @import("takes.zig").Take;
const Step = @import("layers.zig").Step;
const units = @import("units.zig");
const block = units.block;
const Bands = units.Bands;

pub const wide = 8;
const Wide = @Vector(wide, f32);

pub const Both = [2][block]f32;

/// How one way sounds at one moment.
pub const Moment = struct {
    /// In samples, from where it began to the middle of the head.
    delay: f32,
    hearing: head.Hearing,
    /// The pressure in each band.
    loud: Bands,
    /// How much of the outer ear is heard, from 0 to 1. Only what is loud needs it.
    detail: f32,
};

/// What a lane remembers from one block to the next.
pub const Memory = struct {
    /// For each ear: the two steps below the lower edge, the two below the higher one, and what went in and out of the shadow.
    steps: [2][4]f32 = @splat(@splat(0)),
    shadow: [2][2]f32 = @splat(@splat(0)),
};

/// One way of one sound, for one block.
pub const Lane = struct {
    take: Take,
    is_steady: bool,
    /// How many samples ago it began.
    age: f64,
    /// Samples of the take for each that is heard.
    faster: f32,
    from: Moment,
    to: Moment,
    memory: *Memory,
};

/// What the ears and the taps look back at, and a little ahead, because reading between samples needs its neighbours.
const behind = 48;
const behind_taps = 24;
const ahead = 8;
comptime {
    std.debug.assert(behind > head.longest_ear_delay + 4 and behind_taps > head.longest_tap_delay + 2);
}

pub fn mix(lanes: []const Lane, out: *Both) void {
    var heard: [2][block][wide]f32 align(@alignOf(Wide)) = @splat(@splat(@splat(0)));
    for (lanes, 0..) |lane, number| listen(lane, number, &heard);
    for (0..2) |ear| color(lanes, ear, &heard[ear], &out[ear]);
}

/// Everything about one way that depends on when: how long ago it began, the outer ear, and which ear hears it first.
fn listen(lane: Lane, number: usize, heard: *[2][block][wide]f32) void {
    const drift = (lane.to.delay - lane.from.delay) / block;
    const step = @as(f64, lane.faster) - drift;
    var straight: [behind_taps + behind + block + ahead]f32 = undefined;
    read(lane.take, lane.is_steady, lane.age - lane.from.delay - step * (behind_taps + behind), step, &straight);

    var echoed: [behind + block + ahead]f32 = undefined;
    addTaps(lane, &straight, &echoed);

    for (0..2) |ear| {
        const first = lane.from.hearing.delay[ear];
        const change = (lane.to.hearing.delay[ear] - first) / block;
        var one: [block]f32 = undefined;
        glide(&echoed, behind - first, 1 - change, &one);
        for (heard[ear][0..], one) |*to, sample| to[number] = sample;
    }
}

/// Reads a take from `first` on, with silence before and after it.
fn read(take: Take, is_steady: bool, first: f64, step: f64, out: []f32) void {
    const count: i64 = @intCast(take.length());
    var number: usize = 0;
    while (number < out.len) : (number += wide) {
        const from = first + step * @as(f64, @floatFromInt(number));
        var place = nearest(from, step);
        const between = placesBetween(from, step, place);
        if (is_steady) place = @mod(place, count);

        const is_silent = place < 1 - margin or place + wide + 2 > count + margin;
        const eight: Wide = if (is_silent) @splat(0) else readEight(take.samples[@intCast(place + margin - 1)..][0 .. wide + 3], between);
        out[number..][0..wide].* = eight;
    }
}

/// The same from a few samples that are already there. All that is asked for must be in it.
fn glide(from: []const f32, first: f32, step: f32, out: *[block]f32) void {
    var number: usize = 0;
    while (number < block) : (number += wide) {
        const begin = first + step * @as(f32, @floatFromInt(number));
        const place = nearest(begin, step);
        out[number..][0..wide].* = readEight(from[@intCast(place - 1)..][0 .. wide + 3], placesBetween(begin, step, place));
    }
}

/// The whole sample from which the eight places are never farther than one, as long as nothing moves at a third of the speed of sound.
fn nearest(from: anytype, step: @TypeOf(from)) i64 {
    const half = 0.5 * (wide - 1);
    return @intFromFloat(@floor(from + step * half - half));
}

fn placesBetween(from: anytype, step: @TypeOf(from), place: i64) Wide {
    const count = std.simd.iota(f32, wide);
    const first: f32 = @floatCast(from - @as(@TypeOf(from), @floatFromInt(place)));
    const drift: f32 = @floatCast(step - 1);
    return @as(Wide, @splat(first)) + count * @as(Wide, @splat(drift));
}

/// A curve through four neighbours (Catmull and Rom), at eight places side by side.
fn readEight(samples: *const [wide + 3]f32, between: Wide) Wide {
    const a: Wide = samples[0..wide].*;
    const b: Wide = samples[1..][0..wide].*;
    const c: Wide = samples[2..][0..wide].*;
    const d: Wide = samples[3..][0..wide].*;
    const half: Wide = @splat(0.5);
    const first = (c - a) * half;
    const second = a - (b * @as(Wide, @splat(2.5))) + c + c - d * half;
    const third = (d - a) * half + (b - c) * @as(Wide, @splat(1.5));
    return b + between * (first + between * (second + between * third));
}

/// The short echoes of the outer ear.
fn addTaps(lane: Lane, straight: *const [behind_taps + behind + block + ahead]f32, echoed: *[behind + block + ahead]f32) void {
    if (lane.from.detail == 0 and lane.to.detail == 0) {
        @memcpy(echoed, straight[behind_taps..]);
        return;
    }

    const chunks = echoed.len / wide;
    var delays: [head.taps]f32 = lane.from.hearing.taps;
    var change: [head.taps]f32 = undefined;
    for (&change, lane.from.hearing.taps, lane.to.hearing.taps) |*each, from, to| each.* = (to - from) / chunks;
    var detail = lane.from.detail;

    for (0..chunks) |chunk| {
        const place = behind_taps + chunk * wide;
        var sum: Wide = @splat(0);
        inline for (&delays, change, head.tap_loudness) |*delay, later, loud| {
            const whole: usize = @intFromFloat(delay.*);
            const part: Wide = @splat(delay.* - @as(f32, @floatFromInt(whole)));
            const now: Wide = straight[place - whole ..][0..wide].*;
            const before: Wide = straight[place - whole - 1 ..][0..wide].*;
            sum += (now + (before - now) * part) * @as(Wide, @splat(loud));
            delay.* += later;
        }
        const plain: Wide = straight[place..][0..wide].*;
        echoed[chunk * wide ..][0..wide].* = plain + sum * @as(Wide, @splat(detail));
        detail += (lane.to.detail - lane.from.detail) / chunks;
    }
}

/// Everything about eight ways that depends on pitch: walls, air, and the shadow of the head.
fn color(lanes: []const Lane, ear: usize, heard: *const [block][wide]f32, out: *[block]f32) void {
    var steps: [4][wide]f32 = @splat(@splat(0));
    var shadows: [2][wide]f32 = @splat(@splat(0));
    var ramps: [5]Ramp = @splat(.{});
    for (lanes, 0..) |lane, number| {
        for (&steps, lane.memory.steps[ear]) |*eight, one| eight[number] = one;
        for (&shadows, lane.memory.shadow[ear]) |*eight, one| eight[number] = one;
        for (&ramps, partsOf(lane.from, ear), partsOf(lane.to, ear)) |*ramp, from, to| ramp.set(number, from, to);
    }
    var low: [2]Wide = .{ steps[0], steps[1] };
    var high: [2]Wide = .{ steps[2], steps[3] };
    var old: Wide = shadows[0];
    var shaded: Wide = shadows[1];

    const low_part: Wide = @splat(comptime partOf(units.edges[0]));
    const high_part: Wide = @splat(comptime partOf(units.edges[1]));
    const back: Wide = @splat(Shadow.back);
    for (heard, out) |sample, *sum| {
        const new: Wide = sample;
        low[0] += low_part * (new - low[0]);
        low[1] += low_part * (low[0] - low[1]);
        high[0] += high_part * (new - high[0]);
        high[1] += high_part * (high[0] - high[1]);

        const colored = low[1] * ramps[0].next() + (high[1] - low[1]) * ramps[1].next() + (new - high[1]) * ramps[2].next();
        shaded = colored * ramps[3].next() + old * ramps[4].next() + shaded * back;
        old = colored;
        sum.* += @reduce(.Add, shaded);
    }

    steps = .{ low[0], low[1], high[0], high[1] };
    shadows = .{ old, shaded };
    for (lanes, 0..) |lane, number| {
        for (&lane.memory.steps[ear], steps) |*one, eight| one.* = eight[number];
        for (&lane.memory.shadow[ear], shadows) |*one, eight| one.* = eight[number];
    }
}

fn partsOf(moment: Moment, ear: usize) [5]f32 {
    const bright = moment.hearing.bright[ear];
    return .{ moment.loud[0], moment.loud[1], moment.loud[2] * moment.hearing.behind, Shadow.now(bright), Shadow.last(bright) };
}

fn partOf(pitch: f32) f32 {
    return Step.init(pitch).part;
}

/// Eight numbers that change evenly during a block.
const Ramp = struct {
    now: [wide]f32 align(@alignOf(Wide)) = @splat(0),
    change: [wide]f32 align(@alignOf(Wide)) = @splat(0),

    fn set(self: *Ramp, number: usize, from: f32, to: f32) void {
        self.now[number] = from;
        self.change[number] = (to - from) / block;
    }

    fn next(self: *Ramp) Wide {
        const new = @as(Wide, self.now) + @as(Wide, self.change);
        self.now = new;
        return new;
    }
};

/// One sound as it was made, only later: what the room is given.
pub fn addPlain(take: Take, is_steady: bool, age: f64, faster: f32, loud: [2]f32, out: *[block]f32) void {
    var plain: [block]f32 = undefined;
    read(take, is_steady, age, faster, &plain);
    const change = (loud[1] - loud[0]) / block;
    for (out, plain, 0..) |*sum, sample, number| sum.* += sample * (loud[0] + change * @as(f32, @floatFromInt(number + 1)));
}
