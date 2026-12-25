//! Folds everything that is heard with the answer of the place. It runs on the thread of the mixer.
const std = @import("std");
const math = @import("math");
const Answer = @import("answer.zig").Answer;
const channels = @import("answer.zig").channels;
const most_parts = @typeInfo(@FieldType(Answer, "parts")).array.len;
const part = @import("answer.zig").part;
const Both = @import("lanes.zig").Both;
const spectrum = @import("spectrum.zig");
const Spectrum = spectrum.Spectrum;
const block = @import("units.zig").block;
const V3 = math.V3;

/// How much of what comes from the side of an ear is louder in it than in the other.
const aside = 0.6;

pub const Room = struct {
    /// One is heard while the other is made. Whoever makes them may write into the one that is not `heard`, once the mixer took over
    /// the last that it was told of.
    answers: [2]Answer,
    heard: std.atomic.Value(u32),
    /// Known to the mixer alone.
    wanted: u32,

    /// What went in lately: the last two parts as they are, and all others by pitch, the newest at `newest`.
    lately: [2 * part]f32,
    past: [most_parts]Spectrum,
    newest: usize,
    /// How many of the past parts have something in them, counted from the last that did.
    sounding: usize,

    /// What comes out, from everywhere and from three directions, while the next part is gathered.
    out: [channels][part]f32,
    gathered: usize,

    /// Silent. It is too large to be made anywhere else than where it stays.
    pub fn clear(self: *Room) void {
        @memset(std.mem.asBytes(self), 0);
    }

    pub fn mix(self: *Room, in: *const [block]f32, right: V3, both: *Both) void {
        const from = self.gathered;
        @memcpy(self.lately[part + from ..][0..block], in);
        self.hear(from, right, both);

        self.gathered += block;
        if (self.gathered < part) return;
        self.gathered = 0;
        self.fold();
        @memcpy(self.lately[0..part], self.lately[part..]);
    }

    /// Each ear hears what comes from everywhere, and more of what comes from its own side.
    fn hear(self: *const Room, from: usize, right: V3, both: *Both) void {
        for (0..block) |number| {
            const place = from + number;
            const side = aside * (self.out[1][place] * right[0] + self.out[2][place] * right[1] + self.out[3][place] * right[2]);
            both[0][number] += self.out[0][place] - side;
            both[1][number] += self.out[0][place] + side;
        }
    }

    fn fold(self: *Room) void {
        const is_silent = for (self.lately[part..]) |sample| {
            if (sample != 0) break false;
        } else true;
        self.sounding = if (is_silent) self.sounding -| 1 else most_parts;

        const heard = self.heard.raw;
        const wanted = self.wanted;
        if (self.sounding == 0) {
            self.out = @splat(@splat(0));
            self.heard.store(wanted, .release);
            return;
        }

        self.newest = (self.newest + most_parts - 1) % most_parts;
        const newest = &self.past[self.newest];
        newest.* = .{ .real = self.lately };
        spectrum.takeApart(newest);

        self.answerWith(&self.answers[wanted], &self.out);
        if (heard == wanted) return;

        var before: [channels][part]f32 = undefined;
        self.answerWith(&self.answers[heard], &before);
        for (&self.out, before) |*channel, old| for (channel, old, 0..) |*sample, was, number| {
            const share = @as(f32, @floatFromInt(number + 1)) / part;
            sample.* = was + (sample.* - was) * share;
        };
        self.heard.store(wanted, .release);
    }

    fn answerWith(self: *const Room, answer: *const Answer, out: *[channels][part]f32) void {
        for (0..channels / 2) |pair| {
            var sum: Spectrum = .{};
            for (answer.parts[0..answer.count], 0..) |*parts, number| {
                spectrum.addProduct(&sum, &self.past[(self.newest + number) % most_parts], &parts[pair]);
            }
            spectrum.putTogether(&sum);
            @memcpy(&out[2 * pair], sum.real[part..]);
            @memcpy(&out[2 * pair + 1], sum.other[part..]);
        }
    }
};
