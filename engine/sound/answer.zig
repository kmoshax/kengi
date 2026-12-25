//! What the place around the ear answers to one short sound: when it comes back, how loud, and from where. Rays find that out for every
//! 10 ms, and here it becomes something that sounds can be folded with (Schissler and Manocha 2018).
const std = @import("std");
const math = @import("math");
const spectrum = @import("spectrum.zig");
const Spectrum = spectrum.Spectrum;
const Step = @import("layers.zig").Step;
const units = @import("units.zig");
const Bands = units.Bands;
const V3 = math.V3;

/// Samples that are folded at once.
pub const part = spectrum.size / 2;
/// Two seconds. Nothing in a match rings longer without being covered by something else.
const most_parts = 188;
const longest = most_parts * part;

/// Samples that the rays put together.
pub const bin = units.rate / 100;
pub const bins = longest / bin;

/// Of a sound that has the energy 1 at 1 m.
pub const Echoes = struct {
    energy: [bins]Bands = @splat(@splat(0)),
    /// Where it comes from, times the energy of all bands.
    toward: [bins]V3 = @splat(@splat(0)),

    pub fn add(self: *Echoes, after: f32, energy: Bands, toward: V3) void {
        const number: usize = @intFromFloat(@max(0, after) * units.rate / bin);
        if (number >= bins) return;
        self.energy[number] = @as(V3, self.energy[number]) + @as(V3, energy);
        self.toward[number] += toward * math.splat(@reduce(.Add, @as(V3, energy)));
    }

    pub fn whole(self: *const Echoes) f32 {
        var sum: f32 = 0;
        for (self.energy) |energy| sum += @reduce(.Add, @as(V3, energy));
        return sum;
    }
};

/// From everywhere, and from the three directions of the world. Two of them are one complex sound, so that both are folded at once.
pub const channels = 4;

pub const Answer = struct {
    count: usize = 0,
    parts: [most_parts][channels / 2]Spectrum = undefined,

    /// Folding gives everything back `part` samples late, so the answer begins that much earlier. What comes back sooner is left to the
    /// echoes that the mixer hears as ways of their own.
    pub fn make(self: *Answer, echoes: *const Echoes, noise: *const Noise) void {
        self.count = partsIn(echoes);
        for (self.parts[0..self.count], 1..) |*pair, number| {
            pair.* = @splat(.{});
            for (0..part) |place| {
                const all = sampleAt(echoes, noise, number * part + place);
                for (pair, 0..) |*two, which| {
                    // What a fold gives back is this much too loud.
                    two.real[place] = all[2 * which] / spectrum.size;
                    two.other[place] = all[2 * which + 1] / spectrum.size;
                }
            }
            for (pair) |*two| spectrum.takeApart(two);
        }
    }

    /// Up to where a millionth of the energy is left.
    fn partsIn(echoes: *const Echoes) usize {
        const barely = echoes.whole() * 1e-6;
        var left: f32 = 0;
        var last: usize = bins;
        while (last > 0 and left <= barely) {
            last -= 1;
            left += @reduce(.Add, @as(V3, echoes.energy[last]));
        }
        if (left <= barely) return 0;
        return @min(most_parts - 1, (last + 1) * bin / part);
    }
};

fn sampleAt(echoes: *const Echoes, noise: *const Noise, place: usize) [channels]f32 {
    // The loudness goes evenly from the middle of one bin to the middle of the next.
    const between = @as(f32, @floatFromInt(place)) / bin - 0.5;
    const first: usize = @intFromFloat(@max(0, between));
    const next = @min(first + 1, bins - 1);
    if (first >= bins) return @splat(0);
    const share = math.clamp(between - @floor(between), 0, 1);

    const here: V3 = echoes.energy[first];
    const there: V3 = echoes.energy[next];
    const energy = here + (there - here) * math.splat(share);
    const all = @reduce(.Add, energy);
    if (all <= 0) return @splat(0);
    const loud = @sqrt(energy / math.splat(bin)) * math.splat(ending(place));
    const toward = (echoes.toward[first] + (echoes.toward[next] - echoes.toward[first]) * math.splat(share)) / math.splat(all);

    // What comes from one side is the same sound in every channel, and what comes from everywhere is not.
    const same = noise.at(0, place, loud);
    const everywhere = @sqrt(@max(0, 1 - math.dot(toward, toward)) / 3);
    var result: [channels]f32 = undefined;
    result[0] = same;
    for (result[1..], @as([3]f32, toward), 1..) |*channel, way, number| channel.* = same * way + noise.at(number, place, loud) * everywhere;
    return result;
}

/// A place that rings for longer than there is room for ends softly.
fn ending(place: usize) f32 {
    const left = @as(f32, @floatFromInt(longest - @min(place, longest))) / longest;
    return @min(1, left * 4);
}

/// The same for every answer, so that two that follow each other go over into each other without a gap.
pub const Noise = struct {
    /// So far apart the channels read, which makes them different.
    const apart = 7919;
    bands: [longest + channels * apart][3]f32,

    pub fn fill(self: *Noise) void {
        var random: std.Random.DefaultPrng = .init(1);
        const chance = random.random();
        var low: [2]Step = @splat(.init(units.edges[0]));
        var high: [2]Step = @splat(.init(units.edges[1]));
        for (&self.bands) |*bands| {
            const sample = chance.floatNorm(f32);
            const below = low[1].pass(low[0].pass(sample));
            const under = high[1].pass(high[0].pass(sample));
            bands.* = .{ below, under - below, sample - under };
        }
    }

    fn at(self: *const Noise, channel: usize, place: usize, loud: V3) f32 {
        return math.dot(@as(V3, self.bands[place + channel * apart]), loud);
    }
};
