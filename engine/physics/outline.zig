const math = @import("math");
const V3 = math.V3;

/// A flat shape without dents, that can be cut smaller.
pub const Outline = struct {
    points: [most]V3 = undefined,
    count: u8 = 0,

    const most = 48;

    pub fn all(self: *const Outline) []const V3 {
        return self.points[0..self.count];
    }

    pub fn add(self: *Outline, point: V3) void {
        if (self.count == most) return;
        self.points[self.count] = point;
        self.count += 1;
    }

    /// Keeps what is behind a plane.
    pub fn cut(self: *Outline, normal: V3, far: f32) void {
        const whole = self.*;
        self.count = 0;

        for (whole.all(), 0..) |from, index| {
            const to = whole.points[(index + 1) % whole.count];
            const from_out = math.dot(normal, from) - far;
            const to_out = math.dot(normal, to) - far;

            if (from_out <= 0) self.add(from);
            const crosses = (from_out <= 0) != (to_out <= 0);
            if (crosses) self.add(from + (to - from) * math.splat(from_out / (from_out - to_out)));
        }
    }
};
