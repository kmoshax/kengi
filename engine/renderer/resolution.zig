/// How large the world is drawn compared to the screen. It goes down by itself when the GPU cannot keep up.
pub const Resolution = struct {
    scale: f32 = 1,
    /// Never draw smaller, to compare measurements.
    steady: bool = false,
    smooth_ms: f32 = 0,

    const smallest = 0.5;
    /// A little below 60 pictures a second.
    const wanted_ms = 14;

    /// Changes slowly, so it is never seen as a jump. `count` is the number of the picture that took so long.
    pub fn follow(self: *Resolution, gpu_ms: f32, count: u64) void {
        self.smooth_ms = if (self.smooth_ms == 0) gpu_ms else self.smooth_ms * 0.9 + gpu_ms * 0.1;
        if (self.steady or count < 20 or count % 10 != 0) return;

        const wish = self.scale * @sqrt(wanted_ms / @max(self.smooth_ms, 0.1));
        if (self.smooth_ms > 15.5) self.scale = @max(smallest, @max(wish, self.scale - 0.08));
        if (self.smooth_ms < 12) self.scale = @min(1, @min(wish, self.scale + 0.02));
    }

    pub fn of(self: Resolution, width: u32, height: u32) [2]u32 {
        return .{ self.scaled(width), self.scaled(height) };
    }

    fn scaled(self: Resolution, full: u32) u32 {
        return @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * self.scale)));
    }
};
