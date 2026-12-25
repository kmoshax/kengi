const math = @import("math");
const shaders = @import("shaders");
const V3 = math.V3;

/// Decides what to draw, for the eye or for the shadow map that is drawn now.
pub const View = struct {
    frame: *const shaders.Frame,
    shadow: bool,

    /// How far a ball is from the eye, or null when it cannot be seen.
    pub fn sees(self: View, middle: V3, radius: f32) ?f32 {
        const frame = self.frame;
        const way = middle - @as(V3, frame.eye);
        const distance = math.length(way);
        if (self.shadow) return if (throwsShadow(frame.sun, middle, radius)) distance else null;

        const ahead = math.dot(way, frame.forward);
        const aside = @abs(math.dot(way, frame.right));
        const above = @abs(math.dot(way, frame.up));
        const is_seen = ahead >= -radius and
            aside <= ahead * frame.tan_x + radius * @sqrt(1 + frame.tan_x * frame.tan_x) and
            above <= ahead * frame.tan_y + radius * @sqrt(1 + frame.tan_y * frame.tan_y);
        return if (is_seen) distance else null;
    }

    /// Whether the shadow of a ball falls into the map that `sun` leads to, however far away the ball is.
    fn throwsShadow(sun: [16]f32, middle: V3, radius: f32) bool {
        for (0..2) |row| {
            const across: V3 = .{ sun[row], sun[4 + row], sun[8 + row] };
            const place = math.dot(across, middle) + sun[12 + row];
            if (@abs(place) > 1 + radius * math.length(across)) return false;
        }
        return true;
    }
};
