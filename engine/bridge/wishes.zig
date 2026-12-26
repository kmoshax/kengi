//! What whoever sits at this computer wants, as the game passes it on.
const input = @import("input");

/// Said again before every picture.
pub const Wishes = extern struct {
    /// Compared with what is usual.
    mouse_speed: f32 = 1,
    /// From 0 to 1, as loud as it seems.
    volume: f32 = 0.6,
    swaps: input.Swaps = .{},
    /// What is pressed does not reach the match.
    takes_hands: bool = false,
    ends_program: bool = false,
};

/// All that was chosen, as text. The engine keeps it in a file.
pub const Settings = extern struct {
    /// Goes up whenever the game has written something else.
    edition: u32,
    length: u32,
    text: [16384]u8,

    pub fn take(self: *Settings, text: []const u8) void {
        const length = @min(text.len, self.text.len);
        @memcpy(self.text[0..length], text[0..length]);
        self.length = @intCast(length);
    }

    pub fn whole(self: *const Settings) []const u8 {
        return self.text[0..@min(self.length, self.text.len)];
    }
};
