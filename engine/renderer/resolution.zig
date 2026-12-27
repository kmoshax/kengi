//! What is left out by itself when the GPU cannot keep up. First the world is drawn smaller than the screen. When that is not enough, what
//! can wait takes longer to settle: bounced light and the shadows of far things. Only then it is drawn smaller still.
pub const Resolution = struct {
    /// How large the world is drawn compared to the screen.
    scale: f32 = 1,
    /// How much is done in each picture of what can wait, from `least_share` to 1.
    share: f32 = 1,
    /// Never leave anything out, to compare measurements.
    steady: bool = false,
    smooth_ms: f32 = 0,

    const smallest = 0.5;
    const smallest_of_all = 0.38;
    const least_share = 0.25;
    /// A little below 60 pictures a second.
    const wanted_ms = 14;

    /// Changes slowly, so it is never seen as a jump. `count` is the number of the picture that took so long.
    pub fn follow(self: *Resolution, gpu_ms: f32, count: u64) void {
        self.smooth_ms = if (self.smooth_ms == 0) gpu_ms else self.smooth_ms * 0.9 + gpu_ms * 0.1;
        if (self.steady or count < 20 or count % 10 != 0) return;

        if (self.smooth_ms > 15.5) self.doLess();
        if (self.smooth_ms < 12) self.doMore();
    }

    fn doLess(self: *Resolution) void {
        if (self.scale <= smallest and self.share > least_share) {
            self.share = @max(least_share, self.share - 0.15);
            return;
        }
        const least: f32 = if (self.share > least_share) smallest else smallest_of_all;
        self.scale = @max(least, @max(self.wished(), self.scale - 0.08));
    }

    fn doMore(self: *Resolution) void {
        if (self.scale >= smallest and self.share < 1) {
            self.share = @min(1, self.share + 0.05);
            return;
        }
        const most: f32 = if (self.share < 1) smallest else 1;
        self.scale = @min(most, @min(self.wished(), self.scale + 0.02));
    }

    fn wished(self: *const Resolution) f32 {
        return self.scale * @sqrt(wanted_ms / @max(self.smooth_ms, 0.1));
    }

    pub fn of(self: Resolution, width: u32, height: u32) [2]u32 {
        return .{ self.scaled(width), self.scaled(height) };
    }

    fn scaled(self: Resolution, full: u32) u32 {
        return @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * self.scale)));
    }
};
