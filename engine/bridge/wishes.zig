//! What whoever sits at this computer wants, as the game passes it on.
const input = @import("input");

/// Said again before every picture.
pub const Wishes = extern struct {
    /// Compared with what is usual.
    mouse_speed: f32 = 1,
    /// From 0 to 1, as loud as it seems.
    volume: f32 = 0.6,
    swaps: input.Swaps = .{},
    /// What is pressed does not reach the match, or only these keys do not.
    takes_hands: bool = false,
    takes_keys: input.Keys = .{},
    ends_program: bool = false,
    /// Where the hands look from now on, if `turns_hands`: a yaw and a pitch in radians.
    turns_hands: bool = false,
    look: [2]f32 = @splat(0),
};

/// What the game wants to tell the match. Each tick takes one of them along.
pub const Sayings = extern struct {
    count: u32,
    all: [8]input.Said,

    /// Whoever says more at once is not heard.
    pub fn add(self: *Sayings, said: input.Said) void {
        if (self.count >= self.all.len) return;
        self.all[self.count] = said;
        self.count += 1;
    }

    pub fn next(self: *Sayings) input.Said {
        const waiting = self.all[0..@min(self.count, self.all.len)];
        if (waiting.len == 0) return .{};
        const first = waiting[0];
        @memmove(waiting[0 .. waiting.len - 1], waiting[1..]);
        self.count = @intCast(waiting.len - 1);
        return first;
    }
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
