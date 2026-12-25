//! What this package asks the world.
const math = @import("math");
const Hit = @import("physics").Hit;
const V3 = math.V3;

pub const World = struct {
    context: *anyopaque,
    ray: *const fn (*anyopaque, from: V3, direction: V3, reach: f32) f32,
    look: *const fn (*anyopaque, from: V3, direction: V3, reach: f32) ?Hit,

    pub fn hit(self: World, from: V3, direction: V3, reach: f32) ?Hit {
        return self.look(self.context, from, direction, reach);
    }

    /// `reach` when nothing is in the way.
    pub fn distance(self: World, from: V3, direction: V3, reach: f32) f32 {
        return self.ray(self.context, from, direction, reach);
    }

    pub fn isFree(self: World, from: V3, to: V3) bool {
        const far = math.length(to - from);
        return far < 1e-3 or self.distance(from, (to - from) / math.splat(far), far) >= far;
    }
};
