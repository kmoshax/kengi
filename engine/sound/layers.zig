//! Makes sounds out of what is known about how things sound.
const std = @import("std");
const Layer = @import("share.zig").Layer;
const units = @import("units.zig");
const rate = units.rate;
const tau = std.math.tau;

/// How much quieter something is when it counts as gone, in natural logarithms: 60 dB.
pub const gone = 6.9078;

/// No two are the same: pitches differ by so much, from one time to the next.
const wobble = 0.025;

/// Adds nothing to what is in `out`, but writes over it. `is_steady` is for what has no end, and fills all of it.
pub fn make(layer: Layer, is_steady: bool, chance: std.Random, out: []f32) void {
    @memset(out, 0);
    switch (layer.kind) {
        .blast => blast(layer, chance, out),
        .crack => crack(layer, out),
        .ring => ring(layer, chance, out),
        .hiss => hiss(layer, is_steady, chance, out),
        .grains => grains(layer, is_steady, chance, out),
        .beats => beats(layer, chance, out),
        .recording => unreachable,
    }
}

/// How long it is heard, without what comes before it.
pub fn length(layer: Layer) f32 {
    return switch (layer.kind) {
        .blast => 12 * layer.fades,
        .crack => 2 * layer.fades,
        .ring => layer.fades,
        .hiss => layer.rises + layer.fades,
        .grains => layer.rises + layer.fades,
        .beats => layer.rises,
        .recording => 0,
    };
}

/// The wave in front of gas that is let go at once (the form that Friedlander gave it): `fades` is how long it pushes, and then it pulls for longer.
fn blast(layer: Layer, chance: std.Random, out: []f32) void {
    const push = layer.fades * differing(chance);
    for (out, 0..) |*sample, number| {
        const time = units.seconds(number) / push;
        sample.* = (1 - time) * @exp(-time);
    }
    soften(out);
}

/// What something faster than sound drags behind it: a jump up, an even way down, and a jump back. It looks like an N.
fn crack(layer: Layer, out: []f32) void {
    for (out, 0..) |*sample, number| {
        const part = units.seconds(number) / layer.fades;
        sample.* = if (part < 1) 1 - 2 * part else 0;
    }
    soften(out);
}

/// Without this a jump would hold pitches that 48000 samples in a second cannot tell from others.
fn soften(out: []f32) void {
    var last: f32 = 0;
    var before: f32 = 0;
    for (out) |*sample| {
        const now = sample.*;
        sample.* = (now + 2 * last + before) / 4;
        before = last;
        last = now;
    }
}

/// How a bar that hangs free swings when it is struck, against its lowest pitch (Euler and Bernoulli).
const pitches_of_a_bar = [_]f32{ 1, 2.756, 5.404, 8.933, 13.34 };

fn ring(layer: Layer, chance: std.Random, out: []f32) void {
    const lowest = layer.low * differing(chance);
    for (pitches_of_a_bar, 0..) |higher, number| {
        const pitch = lowest * higher * differing(chance);
        if (pitch > 0.45 * rate) return;
        // High ones are weaker and fade sooner.
        const loud = (0.4 + 0.6 * chance.float(f32)) / @as(f32, @floatFromInt(number + 1));
        addSwing(out, .{ .pitch = pitch, .loud = loud, .fades = layer.fades / @sqrt(higher), .begins = 0 });
    }
}

const Swing = struct { pitch: f32, loud: f32, fades: f32, begins: usize };

/// Something that was struck once: `sin(w t) e^(-k t)`, without asking for a sine each time.
fn addSwing(out: []f32, swing: Swing) void {
    if (swing.begins >= out.len) return;
    const turn = tau * swing.pitch / rate;
    const fall = @exp(-gone / (swing.fades * rate));
    const back = 2 * fall * @cos(turn);

    var before: f32 = 0;
    var now = swing.loud * @sin(turn);
    const count: usize = @intFromFloat(swing.fades * rate);
    for (out[swing.begins..][0..@min(count, out.len - swing.begins)]) |*sample| {
        sample.* += before;
        const next = back * now - fall * fall * before;
        before = now;
        now = next;
    }
}

/// Air that rushes: noise between two pitches. Without an end, `rises` is how long gusts take.
fn hiss(layer: Layer, is_steady: bool, chance: std.Random, out: []f32) void {
    var band: Band = .init(layer.low * differing(chance), layer.high * differing(chance));
    var gusts: Gusts = .{ .chance = chance, .every = layer.rises };
    for (out, 0..) |*sample, number| {
        const time = units.seconds(number);
        const loud = if (is_steady) gusts.next() else risenAt(time, layer.rises) * @exp(-gone * @max(0, time - layer.rises) / @max(layer.fades, 1e-4));
        sample.* = band.pass(2 * chance.float(f32) - 1) * loud;
    }
}

fn risenAt(time: f32, rises: f32) f32 {
    if (time >= rises) return 1;
    const part = @sin(time / rises * std.math.pi / 2);
    return part * part;
}

/// Goes up and down slowly, and never the same way.
const Gusts = struct {
    chance: std.Random,
    every: f32,
    from: f32 = 0.6,
    to: f32 = 0.6,
    part: f32 = 0,

    fn next(self: *Gusts) f32 {
        if (self.every == 0) return 1;
        self.part += 1 / (self.every * rate);
        if (self.part >= 1) {
            self.part = 0;
            self.from = self.to;
            self.to = 0.25 + 0.75 * self.chance.float(f32);
        }
        const smooth = self.part * self.part * (3 - 2 * self.part);
        return self.from + (self.to - self.from) * smooth;
    }
};

/// Gas that leaves an engine, `low` times in a second, through a pipe that answers with the pitch `high`. Each of its `count` cylinders
/// sounds a little different, and always the same.
fn beats(layer: Layer, chance: std.Random, out: []f32) void {
    var strengths: [16]f32 = undefined;
    for (&strengths) |*strength| strength.* = 0.7 + 0.3 * chance.float(f32);

    const apart = rate / layer.low;
    const all: usize = @intFromFloat(@as(f32, @floatFromInt(out.len)) / apart);
    for (0..all) |number| {
        const late = 0.02 * chance.float(f32);
        const loud = strengths[number % @min(@max(layer.count, 1), strengths.len)] * (0.92 + 0.16 * chance.float(f32));
        const begins: usize = @intFromFloat((@as(f32, @floatFromInt(number)) + late) * apart);
        addSwing(out, .{ .pitch = layer.high, .loud = loud, .fades = layer.fades, .begins = begins });
        addSwing(out, .{ .pitch = layer.high * 2.7, .loud = loud * 0.35, .fades = layer.fades * 0.5, .begins = begins });
    }
}

/// Many small things that hit each other: gravel, splinters, dry leaves, sparks (as in Nordahl, Serafin and Turchet 2010). There are `count` of them within
/// the time `rises`, and more of them at its beginning.
fn grains(layer: Layer, is_steady: bool, chance: std.Random, out: []f32) void {
    const whole: f32 = if (is_steady) units.seconds(out.len) else layer.rises;
    const count: f32 = @floatFromInt(layer.count);
    const all: usize = @intFromFloat(if (is_steady) count * whole / @max(layer.rises, 0.01) else count);

    for (0..all) |_| {
        const early = chance.float(f32);
        const time = whole * if (is_steady) early else early * early;
        const pitch = layer.low * std.math.pow(f32, layer.high / layer.low, chance.float(f32));
        const size = chance.float(f32);
        addSwing(out, .{
            .pitch = pitch,
            .loud = size * size,
            .fades = layer.fades * (0.5 + chance.float(f32)),
            .begins = @intFromFloat(time * rate),
        });
    }
}

fn differing(chance: std.Random) f32 {
    return 1 + wobble * (2 * chance.float(f32) - 1);
}

/// Lets only what is between two pitches through, twice as steep as one step would.
const Band = struct {
    low: [2]Step,
    high: [2]Step,

    fn init(low: f32, high: f32) Band {
        return .{ .low = @splat(.init(low)), .high = @splat(.init(high)) };
    }

    fn pass(self: *Band, sample: f32) f32 {
        var result = sample;
        for (&self.low) |*step| result -= step.pass(result);
        for (&self.high) |*step| result = step.pass(result);
        return result;
    }
};

/// Follows what it is given, too slowly for high pitches.
pub const Step = struct {
    part: f32,
    now: f32 = 0,

    pub fn init(pitch: f32) Step {
        return .{ .part = 1 - @exp(-tau * @min(pitch, 0.49 * rate) / rate) };
    }

    pub fn pass(self: *Step, sample: f32) f32 {
        self.now += self.part * (sample - self.now);
        return self.now;
    }
};
