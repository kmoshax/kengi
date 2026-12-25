//! Every sound of a game, made before it is heard, so that whoever mixes only has to read.
const std = @import("std");
const Layer = @import("share.zig").Layer;
const Recipe = @import("share.zig").Recipe;
const max_sounds = @import("share.zig").max_sounds;
const layers = @import("layers.zig");
const units = @import("units.zig");
const wave = @import("wave.zig");
const Dir = std.Io.Dir;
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
    takes: [most_takes]Take = undefined,
    take_count: u32 = 0,

    pub fn take(self: *const Sound, chance: u32) ?Take {
        return if (self.take_count == 0) null else self.takes[chance % self.take_count];
    }
};

const most_takes = 6;
/// Of a sound without a recording. Nobody should hear the same twice in a row.
const usual_takes = 4;
/// Seconds of what has no end, and how long its end goes over into its beginning.
const steady_length = 7;
const steady_overlap = 1;
/// The ear adds up what it hears for about so long. It is what a sound level meter calls fast.
const memory_of_ear = 0.125;
/// What is this much below the highest pressure at the beginning or the end of a sound is left out.
const barely = 0.001;

pub const Shelf = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the recordings are. Empty when there are none.
    folder: []const u8,
    /// A sound that was made again leaves its old samples here, because somebody may still hear them.
    memory: std.heap.ArenaAllocator,
    sounds: [max_sounds]Sound = @splat(.{}),
    recipes: [max_sounds]Recipe = @splat(.{}),
    /// How many recordings the game asked for that are not there.
    missing: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) Shelf {
        return .{ .gpa = gpa, .io = io, .folder = folder, .memory = .init(gpa) };
    }

    pub fn deinit(self: *Shelf) void {
        self.memory.deinit();
    }

    /// Makes what is new or was changed.
    pub fn fill(self: *Shelf, recipes: []const Recipe) !void {
        for (recipes, self.recipes[0..recipes.len], self.sounds[0..recipes.len], 0..) |*recipe, *known, *sound, number| {
            if (std.meta.eql(recipe.*, known.*)) continue;
            known.* = recipe.*;
            sound.* = try self.make(recipe.*, number);
        }
    }

    pub fn bytes(self: *const Shelf) usize {
        return self.memory.queryCapacity();
    }

    fn make(self: *Shelf, recipe: Recipe, number: usize) !Sound {
        var scratch: std.heap.ArenaAllocator = .init(self.gpa);
        defer scratch.deinit();

        var recorded: [recipe_layers][]const []f32 = @splat(&.{});
        var take_count: usize = if (recipe.is_steady) 1 else usual_takes;
        for (recipe.layers[0..recipe.layer_count], recorded[0..recipe.layer_count]) |layer, *list| {
            if (layer.kind != .recording) continue;
            list.* = try self.readTakes(scratch.allocator(), std.mem.sliceTo(&layer.name, 0));
            take_count = @min(@max(take_count, list.len), most_takes);
            for (list.*) |take| fadeOut(take, layer.fades);
        }
        const has_recording = for (recorded) |list| {
            if (list.len > 0) break true;
        } else false;
        const leaves_rest_out = recipe.is_replaced and has_recording;

        var sound: Sound = .{ .loudness = recipe.loudness, .is_steady = recipe.is_steady };
        for (0..take_count) |turn| {
            var random: std.Random.DefaultPrng = .init(number * most_takes + turn);
            const mixed = try mix(scratch.allocator(), recipe, recorded[0..recipe.layer_count], leaves_rest_out, turn, random.random());
            const heard = if (recipe.is_steady) closed(mixed) else trimmed(mixed);
            if (heard.len == 0) continue;
            sound.takes[sound.take_count] = try self.keep(heard, recipe.is_steady);
            sound.take_count += 1;
        }
        return sound;
    }

    const recipe_layers = @import("share.zig").max_layers;

    fn mix(gpa: std.mem.Allocator, recipe: Recipe, recorded: []const []const []f32, leaves_rest_out: bool, turn: usize, chance: std.Random) ![]f32 {
        const all = recipe.layers[0..recipe.layer_count];
        var longest: f32 = if (recipe.is_steady) steady_length + steady_overlap else 0;
        if (!recipe.is_steady) for (all, recorded) |layer, takes| {
            const own = if (takes.len == 0) layers.length(layer) else units.seconds(takes[turn % takes.len].len);
            longest = @max(longest, layer.after + own);
        };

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

    fn keep(self: *Shelf, heard: []const f32, is_steady: bool) !Take {
        const memory = self.memory.allocator();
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

    /// `name.wav`, or `name-1.wav` and so on when there are several of the same thing.
    fn readTakes(self: *Shelf, gpa: std.mem.Allocator, name: []const u8) ![]const []f32 {
        if (self.folder.len == 0) return &.{};
        var list: std.ArrayList([]f32) = .empty;
        for (0..most_takes + 1) |number| {
            var text: [512]u8 = undefined;
            const path = if (number == 0)
                try std.fmt.bufPrint(&text, "{s}/{s}.wav", .{ self.folder, name })
            else
                try std.fmt.bufPrint(&text, "{s}/{s}-{d}.wav", .{ self.folder, name, number });
            const file = Dir.cwd().readFileAlloc(self.io, path, gpa, .unlimited) catch |reason| switch (reason) {
                error.FileNotFound => continue,
                else => return reason,
            };
            const recording = wave.read(gpa, file) catch |reason| {
                std.log.err("cannot use the recording {s}: {t}", .{ path, reason });
                continue;
            };
            try list.append(gpa, try atOurRate(gpa, recording));
        }
        if (list.items.len == 0) {
            self.missing += 1;
            std.log.warn("there is no recording {s}/{s}.wav", .{ self.folder, name });
        }
        return list.items;
    }
};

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
