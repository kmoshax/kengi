//! What is under a sheet: skin, or other clothes.
const std = @import("std");
const bones = @import("../bones.zig");
const vectors = @import("../vectors.zig");
const Holds = bones.Holds;
const Rays = @import("../rays.zig").Rays;
const V3 = vectors.V3;

pub const Layer = struct {
    rays: Rays,
    /// Of each point.
    holds: []const Holds,

    pub const Hit = struct {
        layer: *const Layer,
        on: Rays.Hit,

        pub fn holds(self: Hit) Holds {
            const a, const b, const c = self.layer.rays.corners[self.on.triangle];
            const all = self.layer.holds;
            return bones.mixed(&.{ &all[a], &all[b], &all[c] }, &.{ 1 - self.on.second - self.on.third, self.on.second, self.on.third });
        }
    };

    /// The first thing on the way whose outside looks towards it. Through a hole one sees the inside of the other side, which is nothing.
    pub fn hit(self: *const Layer, from: V3, along: V3, reach: f64) ?Hit {
        const found = self.rays.hit(from, along, reach) orelse return null;
        return if (vectors.dot(self.rays.facing(found.triangle), along) < 0) .{ .layer = self, .on = found } else null;
    }
};

/// Several layers, of which the nearest to the outside counts.
pub const Under = struct {
    layers: []const *const Layer,
    shoe: ?Shoe = null,

    pub fn hit(self: Under, from: V3, along: V3, reach: f64) ?Layer.Hit {
        return if (self.shoe) |shoe| shoe.hit(self.layers, from, along, reach) else nearest(self.layers, from, along, reach);
    }

    fn nearest(layers: []const *const Layer, from: V3, along: V3, reach: f64) ?Layer.Hit {
        var best: ?Layer.Hit = null;
        for (layers) |layer| best = layer.hit(from, along, if (best) |known| known.on.far else reach) orelse best;
        return best;
    }
};

/// A shoe is higher than a foot, and everywhere as wide as what is above: one looks for the foot at several heights.
pub const Shoe = struct {
    ground: f64,

    const steps = [_]f64{ 0, 0.008, 0.016, 0.024, 0.034, 0.045 };
    const highest = 0.05;

    fn hit(self: Shoe, layers: []const *const Layer, from: V3, along: V3, reach: f64) ?Layer.Hit {
        const height = from[1] - self.ground;
        const low = self.ground + height * (0.78 + 0.22 * vectors.smooth(0.06, 0.12, height));

        var best: ?Layer.Hit = null;
        for (steps) |up| {
            if (up > 0 and height + up >= highest) continue;
            const beside: V3 = .{ from[0], @max(low, self.ground + 0.004) + up, from[2] };
            const found = Under.nearest(layers, beside, along, reach) orelse continue;
            if (best == null or found.on.far < best.?.on.far) best = found;
        }
        return best;
    }
};
