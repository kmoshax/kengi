//! Where a game program was, looked at a thousand times a second. A check with `--profile` asks for it.

/// Functions that have called each other, from the inside out. 0 after the last one.
pub const Stack = extern struct { addresses: [32]u64 };

pub const Samples = extern struct {
    are_wanted: bool,
    count: u32,
    stacks: [16384]Stack,

    pub fn all(self: *const Samples) []const Stack {
        return self.stacks[0..@min(self.count, self.stacks.len)];
    }
};
