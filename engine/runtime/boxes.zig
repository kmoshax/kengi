const math = @import("math");
const physics = @import("physics");
const V3 = math.V3;

/// One box of a scene.
pub const Block = extern struct { center: [3]f32, size: [3]f32, color: [3]f32 };

/// The boxes of the game's scene, as a part of the world.
pub const Boxes = struct {
    list: []const Block = &.{},

    pub fn near(self: Boxes, low: V3, high: V3, found: *physics.Near) void {
        for (self.list) |box| {
            const half = @as(V3, box.size) * math.splat(0.5);
            const is_apart = @reduce(.Or, @as(V3, box.center) - half > high) or @reduce(.Or, @as(V3, box.center) + half < low);
            if (!is_apart) found.addBox(.{ .center = box.center, .size = box.size });
        }
    }

    pub fn distance(self: Boxes, from: V3, direction: V3, reach: f32) ?f32 {
        var nearest = reach;
        for (self.list) |box| {
            nearest = @min(nearest, physics.rayBox(from, direction, box.center, box.size) orelse continue);
        }
        return if (nearest < reach) nearest else null;
    }
};
