//! What this package asks the world. Whoever answers may be compiled by another backend, so its functions are those of C.
const math = @import("math");
const Hit = @import("physics").Hit;
const V3 = math.V3;

/// Of length 1, and nothing further away than `reach` counts.
pub const Ray = struct { from: V3, direction: V3, reach: f32 };

pub const World = struct {
    context: *anyopaque,
    /// `reach` when nothing is in the way.
    measure: *const fn (*anyopaque, *const Ray) callconv(.c) f32,
    /// False when nothing is in the way.
    look: *const fn (*anyopaque, *const Ray, *Hit) callconv(.c) bool,

    pub fn hit(self: World, from: V3, direction: V3, reach: f32) ?Hit {
        var found: Hit = undefined;
        return if (self.look(self.context, &.{ .from = from, .direction = direction, .reach = reach }, &found)) found else null;
    }

    /// `reach` when nothing is in the way.
    pub fn distance(self: World, from: V3, direction: V3, reach: f32) f32 {
        return self.measure(self.context, &.{ .from = from, .direction = direction, .reach = reach });
    }

    pub fn isFree(self: World, from: V3, to: V3) bool {
        const far = math.length(to - from);
        return far < 1e-3 or self.distance(from, (to - from) / math.splat(far), far) >= far;
    }
};
