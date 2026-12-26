//! Makes the takes of a sound out of its recipe and its recordings, each with thousands of samples.
const std = @import("std");
const hot = @import("hot");
const Recipe = @import("share.zig").Recipe;
const layers = @import("layers.zig");
const units = @import("units.zig");
const wave = @import("wave.zig");
const rate = units.rate;

/// One way in which a sound can turn out. It is as loud as 94 dB.
pub const Take = struct {
    /// With `margin` zeros on both sides. What has no end has its other end there.
    samples: []const f32,
    /// The highest pressure in each block.
    course: []const f32,

    pub fn length(self: Take) usize {
        return self.samples.len - 2 * margin;
    }
};

/// So far outside of a take may be read.
pub const margin = 64;

pub const Sound = struct {
    /// Decibels, 1 m away.
    loudness: f32 = 0,
    is_steady: bool = false,
    takes: [most]Take = @splat(.{ .samples = &.{}, .course = &.{} }),
    take_count: u32 = 0,

    pub fn take(self: *const Sound, chance: u32) ?Take {
        return if (self.take_count == 0) null else self.takes[chance % self.take_count];
    }
};

/// Of one sound.
pub const most = 6;
/// Of a sound without a recording. Nobody should hear the same twice in a row.
const usual_takes = 4;
/// Seconds of what has no end, and how long its end goes over into its beginning. A recording of rain is heard up to the longest, so that
/// nobody hears it come again.
const steady_length = 7;
const longest_steady = 24;
const steady_overlap = 1;
/// The ear adds up what it hears for about so long. It is what a sound level meter calls fast.
const memory_of_ear = 0.125;
/// What is this much below the highest pressure at the beginning or the end of a sound is left out.
const barely = 0.001;

pub const Mistake = std.mem.Allocator.Error || error{ BadWave, UnknownWave };

/// A file as we play it. Of what is recorded with `fades`, only the beginning is left.
pub const read = hot.function("takes.read", readNow);

fn readNow(gpa: std.mem.Allocator, file: []const u8, fades: f32) Mistake![]f32 {
    const samples = try atOurRate(gpa, try wave.read(gpa, file));
    fadeOut(samples, fades);
    return samples;
}

/// `recorded` has the recordings of each layer. What is heard later lives in `memory`, and everything else in `scratch`. Each `number`
/// brings chances of its own.
pub const make = hot.function("takes.make", makeNow);

fn makeNow(memory: std.mem.Allocator, scratch: std.mem.Allocator, recipe: *const Recipe, recorded: []const []const []f32, number: usize) Mistake!Sound {
    var take_count: usize = if (recipe.is_steady) 1 else usual_takes;
    var has_recording = false;
    for (recorded) |list| {
        if (list.len == 0) continue;
        take_count = @min(@max(take_count, list.len), most);
        has_recording = true;
    }
    const leaves_rest_out = recipe.is_replaced and has_recording;

    var sound: Sound = .{ .loudness = recipe.loudness, .is_steady = recipe.is_steady };
    for (0..take_count) |turn| {
        var random: std.Random.DefaultPrng = .init(number * most + turn);
        const mixed = try mix(scratch, recipe.*, recorded, leaves_rest_out, turn, random.random());
        const heard = if (recipe.is_steady) closed(mixed) else trimmed(mixed);
        if (heard.len == 0) continue;
        sound.takes[sound.take_count] = try keep(memory, heard, recipe.is_steady);
        sound.take_count += 1;
    }
    return sound;
}

fn mix(gpa: std.mem.Allocator, recipe: Recipe, recorded: []const []const []f32, leaves_rest_out: bool, turn: usize, chance: std.Random) ![]f32 {
    const all = recipe.layers[0..recipe.layer_count];
    var longest: f32 = 0;
    for (all, recorded) |layer, takes| {
        const own = if (takes.len > 0) units.seconds(takes[turn % takes.len].len) else if (recipe.is_steady) 0 else layers.length(layer);
        longest = @max(longest, layer.after + own);
    }
    if (recipe.is_steady) longest = std.math.clamp(longest, steady_length + steady_overlap, longest_steady);

    const sum = try gpa.alloc(f32, @intFromFloat(longest * rate));
    const one = try gpa.alloc(f32, sum.len);
    @memset(sum, 0);
    for (all, recorded) |layer, takes| {
        const begin = @min(sum.len, @as(usize, @intFromFloat(layer.after * rate)));
        const part = one[0 .. sum.len - begin];
        if (layer.kind == .recording) {
            if (takes.len == 0) continue;
            copyRepeated(part, takes[turn % takes.len], recipe.is_steady);
        } else if (leaves_rest_out) continue else layers.make(layer, recipe.is_steady, chance, part);

        const louder = units.fromDecibels(layer.louder + 2 * chance.float(f32) - 1) / @max(loudest(part), 1e-9);
        for (sum[begin..], part) |*to, sample| to.* += sample * louder;
    }
    return sum;
}

/// A recording holds the answer of the place where it was made. Whoever wants only the beginning leaves the rest to our own places.
fn fadeOut(take: []f32, fades: f32) void {
    if (fades == 0) return;
    for (take, 0..) |*sample, number| sample.* *= @exp(-layers.gone * units.seconds(number) / fades);
}

fn copyRepeated(to: []f32, from: []const f32, is_steady: bool) void {
    @memset(to, 0);
    if (is_steady) {
        for (to, 0..) |*sample, number| sample.* = from[number % from.len];
    } else {
        const count = @min(to.len, from.len);
        @memcpy(to[0..count], from[0..count]);
    }
}

/// Its end fades out while its beginning fades in, so that it can go on for ever.
fn closed(samples: []f32) []f32 {
    const overlap = steady_overlap * rate;
    const whole = samples[0 .. samples.len - overlap];
    for (whole[0..overlap], samples[whole.len..], 0..) |*first, last, number| {
        const part = @as(f32, @floatFromInt(number)) / overlap;
        first.* = first.* * @sqrt(part) + last * @sqrt(1 - part);
    }
    return whole;
}

fn trimmed(samples: []f32) []f32 {
    var highest: f32 = 0;
    for (samples) |sample| highest = @max(highest, @abs(sample));
    if (highest == 0) return samples[0..0];

    const first = for (samples, 0..) |sample, number| {
        if (@abs(sample) > highest * 10 * barely) break number;
    } else 0;
    var end = samples.len;
    while (@abs(samples[end - 1]) < highest * barely) end -= 1;

    // Whatever is left there would be a click.
    const heard = samples[first..end];
    const fade = @min(heard.len, rate / 200);
    for (heard[heard.len - fade ..], 0..) |*sample, number| {
        sample.* *= 1 - @as(f32, @floatFromInt(number + 1)) / @as(f32, @floatFromInt(fade));
    }
    return heard;
}

fn keep(memory: std.mem.Allocator, heard: []const f32, is_steady: bool) !Take {
    const samples = try memory.alloc(f32, heard.len + 2 * margin);
    @memset(samples, 0);
    const louder = 1 / @max(loudest(heard), 1e-9);
    for (samples[margin..][0..heard.len], heard) |*to, sample| to.* = sample * louder;
    if (is_steady) {
        @memcpy(samples[0..margin], samples[heard.len..][0..margin]);
        @memcpy(samples[margin + heard.len ..], samples[margin..][0..margin]);
    }

    const course = try memory.alloc(f32, std.math.divCeil(usize, heard.len, units.block) catch unreachable);
    for (course, 0..) |*highest, number| {
        const from = margin + number * units.block;
        highest.* = 0;
        for (samples[from..@min(from + units.block, margin + heard.len)]) |sample| highest.* = @max(highest.*, @abs(sample));
    }
    return .{ .samples = samples, .course = course };
}

/// The highest pressure as the ear feels it, which adds up what comes close together.
fn loudest(samples: []const f32) f32 {
    const part = 1 / (memory_of_ear * @as(f32, rate));
    var now: f32 = 0;
    var highest: f32 = 0;
    for (samples) |sample| {
        now += part * (sample * sample - now);
        highest = @max(highest, now);
    }
    return @sqrt(highest);
}

/// Reads between the samples of a recording that has more or fewer of them in a second.
fn atOurRate(gpa: std.mem.Allocator, recording: wave.Recording) ![]f32 {
    if (recording.rate == rate or recording.samples.len == 0) return recording.samples;

    const step = @as(f64, @floatFromInt(recording.rate)) / rate;
    const count: usize = @intFromFloat(@as(f64, @floatFromInt(recording.samples.len)) / step);
    const result = try gpa.alloc(f32, count);
    const between: Between = .init(@floatCast(@min(1, 1 / step)));
    for (result, 0..) |*sample, number| sample.* = between.read(recording.samples, @as(f64, @floatFromInt(number)) * step);
    return result;
}

/// What a wave is between two samples: a sum of the samples around it, each times a sine that fades (Hann's window).
const Between = struct {
    const reach = 16;
    const fine = 256;
    weights: [reach * fine + 2]f32,

    /// `highest` is the highest pitch that may be left, against the highest that the recording can hold.
    fn init(highest: f32) Between {
        var self: Between = undefined;
        for (&self.weights, 0..) |*weight, number| {
            const away = @as(f32, @floatFromInt(number)) / fine;
            const angle = std.math.pi * away * highest;
            const wide = if (number == 0) 1 else @sin(angle) / angle;
            const fading = if (away >= reach) 0 else 0.5 + 0.5 * @cos(std.math.pi * away / reach);
            weight.* = highest * wide * fading;
        }
        return self;
    }

    fn read(self: *const Between, samples: []const f32, place: f64) f32 {
        const middle: i64 = @intFromFloat(place);
        var sum: f32 = 0;
        var number = middle - reach + 1;
        while (number <= middle + reach) : (number += 1) {
            if (number < 0 or number >= samples.len) continue;
            const away: f32 = @floatCast(@abs(place - @as(f64, @floatFromInt(number))) * fine);
            const whole: usize = @intFromFloat(away);
            if (whole > reach * fine) continue;
            const part = away - @floor(away);
            sum += samples[@intCast(number)] * (self.weights[whole] * (1 - part) + self.weights[whole + 1] * part);
        }
        return sum;
    }
};
