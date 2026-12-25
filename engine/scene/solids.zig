const math = @import("math");
const physics = @import("physics");
const Solid = @import("scene.zig").Solid;
const V3 = math.V3;

/// The solid shapes of a map file, as a part of the world.
pub const Solids = struct {
    list: []const Solid = &.{},
    planes: []const physics.Plane = &.{},

    pub fn near(self: Solids, low: V3, high: V3, found: *physics.Near) void {
        for (self.list) |solid| {
            const is_apart = @reduce(.Or, @as(V3, solid.low) > high) or @reduce(.Or, @as(V3, solid.high) < low);
            if (!is_apart) found.addShape(self.shapeOf(solid));
        }
    }

    pub fn distance(self: Solids, from: V3, direction: V3, reach: f32) ?f32 {
        var nearest = reach;
        for (self.list) |solid| {
            if (solid.planes.lets_rays_through) continue;
            nearest = @min(nearest, physics.rayShape(from, direction, self.shapeOf(solid), nearest) orelse continue);
        }
        return if (nearest < reach) nearest else null;
    }

    fn shapeOf(self: Solids, solid: Solid) physics.Shape {
        return .{ .low = solid.low, .high = solid.high, .planes = self.planes[solid.first..][0..solid.planes.count] };
    }
};
