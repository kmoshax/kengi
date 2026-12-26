//! What people pressed in a match that is played again.
const Input = @import("input").Input;

/// What one of them pressed in one tick.
pub const Press = extern struct { tick: u32, slot: u32, input: Input };

/// Who sits in one place of a match. A person has a number of their own, and is known by it when they come again.
pub const Seat = extern struct {
    kind: enum(u32) { free, bot, person } = .free,
    unused: u32 = 0,
    who: u64 = 0,
};

pub const Script = struct {
    presses: []const Press = &.{},

    /// Nothing before and after what is known.
    pub fn at(self: Script, tick: u32, slot: usize) ?Input {
        for (self.presses) |press| {
            if (press.tick == tick and press.slot == slot) return press.input;
        }
        return null;
    }
};
