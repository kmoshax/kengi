//! What is left out by itself when the GPU cannot keep up. First the world is drawn smaller than the picture that it is gathered in. When
//! that is not enough, what can wait takes longer to settle: bounced light and the shadows of far things. Only then the picture itself gets
//! smaller than the screen. What lies over it, such as letters, always has all its pixels.
const std = @import("std");

pub const Resolution = struct {
    /// How large the world is drawn compared to the picture.
    scale: f32 = 1,
    /// How much is done in each picture of what can wait, from `least_share` to 1.
    share: f32 = 1,
    /// How large the picture is compared to the screen. Another size takes new images, so it changes by large steps, and seldom.
    canvas: f32 = 1,
    /// When that was.
    changed_at: u64 = 0,
    /// So many milliseconds a picture may take.
    wanted_ms: f32 = usual_ms,
    /// Never leave anything out, to compare measurements.
    steady: bool = false,
    smooth_ms: f32 = 0,

    /// A little less than there is at 60 pictures a second.
    const usual_ms = 14;
    /// Nobody waits for pictures that come this fast. To have even more of them, the world is only drawn a little coarser.
    const quick_ms = 8.5;
    const sharp_enough = 0.77;
    const smallest = 0.5;
    const canvases = [_]f32{ 1, 0.8, 0.65, 0.5 };
    const pictures_between_canvases = 60;
    const least_share = 0.1;

    /// Follows a screen that shows so many pictures a second. A faster one is worth a slightly coarser world, but not a smaller picture.
    pub fn aimAt(self: *Resolution, pictures_a_second: f32) void {
        const share_of_time = usual_ms * 60.0 / 1000.0;
        self.wanted_ms = std.math.clamp(share_of_time * 1000 / pictures_a_second, 5, usual_ms);
    }

    /// Changes slowly, so it is never seen as a jump. `count` is the number of the picture that took so long.
    pub fn follow(self: *Resolution, gpu_ms: f32, count: u64) void {
        self.smooth_ms = if (self.smooth_ms == 0) gpu_ms else self.smooth_ms * 0.9 + gpu_ms * 0.1;
        if (self.steady or count < 20 or count % 10 != 0) return;

        const quick = @max(self.wanted_ms, quick_ms);
        const most_ms = if (self.scale > sharp_enough) self.wanted_ms else quick;
        const least_ms = if (self.scale < sharp_enough) quick else self.wanted_ms;
        if (self.smooth_ms > most_ms * 1.1) self.doLess(most_ms, count);
        if (self.smooth_ms < least_ms * 0.85) self.doMore(least_ms, count);
    }

    fn doLess(self: *Resolution, wanted_ms: f32, count: u64) void {
        if (self.scale > smallest) {
            const least: f32 = if (self.scale > sharp_enough) sharp_enough else smallest;
            self.scale = @max(least, self.wished(wanted_ms), self.scale - 0.08);
        } else if (self.share > least_share) {
            self.share = @max(least_share, self.share - 0.2);
        } else if (self.smooth_ms > usual_ms) self.change(count, 1);
    }

    fn doMore(self: *Resolution, wanted_ms: f32, count: u64) void {
        // The next larger one has to fit without making anything else smaller at once.
        const has_much_room = self.smooth_ms < wanted_ms * 0.6;
        if (self.canvas < 1) {
            if (has_much_room) self.change(count, -1);
        } else if (self.share < 1) {
            self.share = @min(1, self.share + 0.05);
        } else {
            const most: f32 = if (self.scale < sharp_enough) sharp_enough else 1;
            self.scale = @min(most, self.wished(wanted_ms), self.scale + 0.02);
        }
    }

    fn change(self: *Resolution, count: u64, step: i32) void {
        if (count - self.changed_at < pictures_between_canvases) return;
        const place: i32 = @intCast(std.mem.indexOfScalar(f32, &canvases, self.canvas).?);
        const wanted = std.math.clamp(place + step, 0, canvases.len - 1);
        if (wanted == place) return;
        self.canvas = canvases[@intCast(wanted)];
        self.changed_at = count;
    }

    /// So large it could be drawn in that time.
    fn wished(self: *const Resolution, wanted_ms: f32) f32 {
        return self.scale * @sqrt(wanted_ms / @max(self.smooth_ms, 0.1));
    }

    pub fn of(self: Resolution, picture: [2]u32) [2]u32 {
        return .{ self.scaled(picture[0]), self.scaled(picture[1]) };
    }

    fn scaled(self: Resolution, full: u32) u32 {
        return @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * self.scale)));
    }
};
