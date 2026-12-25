const math = @import("math");
const shaders = @import("shaders");
const V3 = math.V3;

/// Decides what to draw, for the eye or for the shadow map.
pub const View = struct {
    frame: *const shaders.Frame,
    shadow: bool,

    /// How far a ball is from the eye, or null when it cannot be seen.
    pub fn sees(self: View, middle: V3, radius: f32) ?f32 {
        const frame = self.frame;
        const way = middle - @as(V3, frame.eye);
        const distance = math.length(way);
        // Shadows come from up to this far away, along the light.
        if (self.shadow) return if (distance < radius + 75) distance else null;

        const ahead = math.dot(way, frame.forward);
        const aside = @abs(math.dot(way, frame.right));
        const above = @abs(math.dot(way, frame.up));
        const is_seen = ahead >= -radius and
            aside <= ahead * frame.tan_x + radius * @sqrt(1 + frame.tan_x * frame.tan_x) and
            above <= ahead * frame.tan_y + radius * @sqrt(1 + frame.tan_y * frame.tan_y);
        return if (is_seen) distance else null;
    }
};
