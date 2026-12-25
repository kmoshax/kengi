//! When the server puts our own player somewhere else than we had guessed, the picture does not jump: what was wrong fades away.
const worlds = @import("world.zig");
const shifted = @import("blend.zig").shifted;
const World = worlds.World;

/// In seconds. After three times as long nothing of it can be seen.
const patience = 0.08;

pub const Drift = struct {
    /// What was shown, and what would have been right at that moment.
    shown: *World,
    right: *World,
    /// What is shown while the server's answer is worked in.
    waiting: *World,
    began: f64 = 0,

    /// The server has answered, and `guessed` is what we have until now.
    pub fn begin(self: *Drift, guessed: *World, slot: u32, clock: f64) void {
        inline for (worlds.things) |Known| if (Known.is_played and slot < Known.max) {
            const place = &self.waiting.pool(Known).places[slot];
            place.* = guessed.pool(Known).places[slot];
            self.move(Known, place, slot, clock);
        };
    }

    /// `corrected` is what follows from the answer at the same moment.
    pub fn end(self: *Drift, corrected: *World, slot: u32, clock: f64) void {
        inline for (worlds.things) |Known| if (Known.is_played and slot < Known.max) {
            self.shown.pool(Known).places[slot] = self.waiting.pool(Known).places[slot];
            self.right.pool(Known).places[slot] = corrected.pool(Known).places[slot];
        };
        self.began = clock;
    }

    /// Moves what we are now to where it is shown.
    pub fn move(self: *const Drift, comptime Known: type, place: *worlds.Pool(Known).Place, slot: usize, clock: f64) void {
        const was = &self.shown.pool(Known).places[slot];
        const right = &self.right.pool(Known).places[slot];
        const is_same = place.isThere() and was.isThere() and right.isThere() and was.life == place.life and right.life == place.life;
        if (is_same) place.data = shifted(place.data, right.data, was.data, @exp(-@max(0, clock - self.began) / patience));
    }
};
