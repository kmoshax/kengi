//! What of all the loudness in the world reaches a loudspeaker. A shot has ten million times the pressure of a breath, and speakers
//! have room for a few hundred. So there is a window, as in Battlefield (Frostbite's HDR audio): something loud moves it up at once,
//! and everything else is quieter then. Afterwards it comes down slowly, and the quiet things return.
const std = @import("std");
const units = @import("units.zig");
const block = units.block;
const Both = @import("lanes.zig").Both;

/// Highest pressures, in decibels. The loudest thing there is just fits.
const loudest = 166.0;
const top = -1.0;
/// From here on, three decibels in the world are one in the speakers.
const pressed_from = 72.0;
const pressed = 3.0;
/// Decibels in a second.
const falls = 110.0;

pub const Window = struct {
    /// Everything arrives one block later, because the window has to move before something loud arrives.
    waiting: Both = @splat(@splat(0)),
    /// What the window stands at now, in decibels.
    level: f32 = 0,
    /// How much louder the waiting block may become, and how much louder the last one was at its end.
    allowed: f32 = 0.1,
    louder: f32 = 0.1,

    /// Never gives anything above 1: between two blocks the louder one of them decides.
    pub fn pass(self: *Window, new: *const Both, out: *[block][2]f32) void {
        const highest = units.loudnessOf(highestOf(new));
        self.level = @max(highest, self.level - falls * units.seconds(block));
        const allowed = units.fromDecibels(shownAs(self.level) - self.level + units.one_pascal);

        const end = @min(self.allowed, allowed);
        const change = (end - self.louder) / block;
        for (out, 0..) |*both, number| {
            const louder = self.louder + change * @as(f32, @floatFromInt(number + 1));
            both.* = .{ self.waiting[0][number] * louder, self.waiting[1][number] * louder };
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

fn highestOf(both: *const Both) f32 {
    var highest: f32 = 0;
    for (both) |ear| for (ear) |sample| {
        highest = @max(highest, @abs(sample));
    };
    return highest;
}
