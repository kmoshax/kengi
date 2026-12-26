const math = @import("math");
const physics = @import("physics.zig");
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const splat = math.splat;

/// A box that may be turned, ready to be bumped into.
pub const TurnedBox = extern struct {
    /// The corners of the upright box around it.
    low: [3]f32,
    /// Tells it apart from others.
    key: u32 = 0,
    /// Nothing moves it but the game.
    is_fixed: bool = false,
    /// Somebody is so near that they may push it, or what it stands on.
    has_visitor: bool = false,
    high: [3]f32,
    planes: [6]physics.Plane,

    pub fn init(center: V3, turned: Q, size: V3) TurnedBox {
        const half = size * splat(0.5);
        var box: TurnedBox = .{ .low = undefined, .high = undefined, .planes = undefined };
        var around: V3 = @splat(0);
        inline for (0..3) |axis| {
            var way: V3 = @splat(0);
            way[axis] = 1;
            const normal = rotation.turn(turned, way);
            const along = math.dot(normal, center);
            box.planes[axis * 2] = .{ .normal = normal, .far = half[axis] + along };
            box.planes[axis * 2 + 1] = .{ .normal = -normal, .far = half[axis] - along };
            around += @abs(normal) * splat(half[axis]);
        }
        box.low = center - around;
        box.high = center + around;
        return box;
    }

    pub fn middle(self: *const TurnedBox) V3 {
        return (@as(V3, self.low) + @as(V3, self.high)) * splat(0.5);
    }

    /// All eight.
    pub fn corners(self: *const TurnedBox) [8]V3 {
        const center = self.middle();
        var found: [8]V3 = @splat(center);
        for (&found, 0..) |*corner, number| {
            inline for (0..3) |axis| {
                const plane = &self.planes[axis * 2 + (number >> axis & 1)];
                corner.* += @as(V3, plane.normal) * splat(plane.far - math.dot(@as(V3, plane.normal), center));
            }
        }
        return found;
    }

    fn shape(self: *const TurnedBox) physics.Shape {
        return .{ .low = self.low, .high = self.high, .planes = &self.planes };
    }
};

/// Many of them, as a part of the world. They must stay where they are for as long as somebody moves among them.
pub const TurnedBoxes = struct {
    list: []const TurnedBox = &.{},

    pub fn near(self: TurnedBoxes, low: V3, high: V3, found: *physics.Near) void {
        for (self.list) |*box| {
            const is_apart = @reduce(.Or, @as(V3, box.low) > high) or @reduce(.Or, @as(V3, box.high) < low);
            if (!is_apart) found.addShape(box.shape());
        }
    }

    pub fn distance(self: TurnedBoxes, from: V3, direction: V3, reach: f32) ?f32 {
        var nearest = reach;
        for (self.list) |*box| nearest = @min(nearest, physics.rayShape(from, direction, box.shape(), nearest) orelse continue);
        return if (nearest < reach) nearest else null;
    }
};
