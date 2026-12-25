//! What of all the loudness in the world reaches a loudspeaker. A shot has ten million times the pressure of a breath, and speakers
//! have room for a few hundred. So there is a window, as in Battlefield (Frostbite's HDR audio): something loud moves it up at once,
//! and everything else is quieter then. Afterwards it comes down slowly, and the quiet things return.
const std = @import("std");
const units = @import("units.zig");
const block = units.block;
const Both = @import("lanes.zig").Both;

/// Loudness over two blocks, because no ear hears how high one short tip is. In decibels, and what the loudest thing becomes in the
/// speakers. Tips that are higher than that are rounded.
const loudest = 150.0;
const top = -9.0;
/// Up to here the wave stays as it is, and nothing gets above 1.
pub const rounded_from = 0.6;
/// From here on, three decibels in the world are one in the speakers.
const pressed_from = 72.0;
const pressed = 3.0;
/// Decibels in a second.
const falls = 110.0;
/// If the window came down as fast while a place still answers a shot, it would bring the answer up again, and every room would seem to
/// ring three times as long as it does.
const falls_while_answering = 10.0;
const still_heard = units.fromDecibels(-70);

/// `answers` is what the place sends back of everything.
pub const Window = struct {
    ways: Pane = .{},
    answers: Pane = .{},
    /// The energy of the last block, for each sample.
    energy: f32 = 0,

    /// Both together decide how high the window has to be, and the answers are never made louder than the rest.
    pub fn pass(self: *Window, ways: *const Both, answers: *const Both, out: *[block][2]f32) void {
        const energy = energyOf(ways, answers);
        const loud = units.loudnessOf(@sqrt((energy + self.energy) / 2));
        self.energy = energy;
        out.* = @splat(@splat(0));
        const rings = @sqrt(energyOf(answers, &silence)) * self.answers.louder > still_heard;
        self.ways.pass(ways, loud, falls, out);
        self.answers.pass(answers, loud, if (rings) falls_while_answering else falls, out);
        for (out) |*both| both.* = .{ rounded(both[0]), rounded(both[1]) };
    }

    /// How much louder everything is now than it would be alone.
    pub fn louder(self: *const Window) f32 {
        return self.ways.louder;
    }
};

const silence: Both = @splat(@splat(0));

const Pane = struct {
    /// Everything arrives one block later, because the window has to move before something loud arrives.
    waiting: Both = @splat(@splat(0)),
    /// What the window stands at now, in decibels.
    level: f32 = 0,
    /// How much louder the waiting block may become, and how much louder the last one was at its end.
    allowed: f32 = 0.1,
    louder: f32 = 0.1,

    /// Between two blocks the louder one of them decides.
    fn pass(self: *Pane, new: *const Both, loud: f32, falling: f32, out: *[block][2]f32) void {
        self.level = @max(loud, self.level - falling * units.seconds(block));
        const allowed = units.fromDecibels(shownAs(self.level) - self.level + units.one_pascal);

        const end = @min(self.allowed, allowed);
        const change = (end - self.louder) / block;
        for (out, 0..) |*both, number| {
            const louder = self.louder + change * @as(f32, @floatFromInt(number + 1));
            both[0] += self.waiting[0][number] * louder;
            both[1] += self.waiting[1][number] * louder;
        }
        self.waiting = new.*;
        self.allowed = allowed;
        self.louder = end;
    }

    /// In decibels, where 0 is the most that a speaker can do.
    fn shownAs(level: f32) f32 {
        const under = loudest - @min(level, loudest);
        const pressed_part = loudest - pressed_from;
        return if (under < pressed_part) top - under / pressed else top - pressed_part / pressed - (under - pressed_part);
    }
};

/// Of the louder ear, for each sample.
fn energyOf(ways: *const Both, answers: *const Both) f32 {
    var most: f32 = 0;
    for (ways, answers) |ear, same_ear| {
        var sum: f32 = 0;
        for (ear, same_ear) |sample, answer| {
            const both = sample + answer;
            sum += both * both;
        }
        most = @max(most, sum / block);
    }
    return most;
}

/// Goes over into a curve that comes near 1 and never gets there.
fn rounded(sample: f32) f32 {
    const over = @abs(sample) - rounded_from;
    if (over <= 0) return sample;
    const left = 1 - rounded_from;
    return std.math.copysign(rounded_from + left * over / (over + left), sample);
}
