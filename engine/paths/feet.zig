//! One step of somebody who finds out where a way leads.
const math = @import("math");
const physics = @import("physics");
const Solids = @import("scene").Solids;
const Around = @import("around.zig").Around;
const flat = @import("paths.zig").flat;
const V3 = math.V3;
const splat = math.splat;

/// How large somebody is, how high a stair may be, and how high they jump.
pub const Stride = extern struct { size: [3]f32, stair: f32, leap: f32 };

pub const Arrival = struct { place: V3, leaps: bool };

pub const Feet = struct {
    map: Solids,
    stride: Stride,
    around: Around = .{},

    /// How far one goes at once, in metres.
    pub const apart = 0.5;
    /// Whoever came less far than this part of it has run into something.
    const enough = 0.6;
    /// Nobody goes on over a stair in one piece.
    const pieces = 3;
    /// How far a jump leads at least.
    const leap_length = 1.1;
    const deepest_drop = 4;
    /// In seconds. How long something takes does not matter here.
    const moment = 0.05;

    pub const directions = [_]V3{
        .{ 1, 0, 0 },  .{ 0.7071, 0, 0.7071 },   .{ 0, 0, 1 },  .{ -0.7071, 0, 0.7071 },
        .{ -1, 0, 0 }, .{ -0.7071, 0, -0.7071 }, .{ 0, 0, -1 }, .{ 0.7071, 0, -0.7071 },
    };

    /// Comes before any step from a place. Gives false where nobody can go on.
    pub fn stand(self: *Feet, at: V3) bool {
        const half = @as(V3, self.stride.size) * splat(0.5);
        const beside = leap_length + half[0] + 0.5;
        const low = at - V3{ beside, half[1] + deepest_drop + 0.5, beside };
        const high = at + V3{ beside, half[1] + self.stride.leap + 0.5, beside };
        return self.around.find(self.map, low, high);
    }

    pub fn go(self: *const Feet, from: V3, direction: usize) ?Arrival {
        const way = directions[direction];
        const walked = self.walk(from, way * splat(apart));
        if (flat(walked - from) >= apart * enough) {
            return .{ .place = self.fallen(walked) orelse return null, .leaps = false };
        }
        const is_straight = direction % 2 == 0;
        if (!is_straight) return null;
        return .{ .place = self.leap(from, way) orelse return null, .leaps = true };
    }

    /// Whether nothing but a step or two is between two places.
    pub fn canWalk(self: *const Feet, from: V3, to: V3) bool {
        const way = V3{ to[0] - from[0], 0, to[2] - from[2] };
        if (flat(way) < 0.05) return @abs(to[1] - from[1]) < self.stride.stair;
        const there = self.walk(from, way);
        return flat(there - to) < 0.1 and @abs(there[1] - to[1]) < self.stride.stair;
    }

    fn walk(self: *const Feet, from: V3, way: V3) V3 {
        const count = @ceil(flat(way) / (apart / @as(f32, pieces)) - 0.01);
        const velocity = way / splat(count * moment) - V3{ 0, 0.5, 0 };
        var place = from;
        var left = count;
        while (left > 0) : (left -= 1) {
            const moved = physics.slide(.{ .around = &self.around }, place, velocity, self.stride.size, self.stride.stair, moment);
            place = moved.position;
        }
        return place;
    }

    /// Up as high as it goes, over whatever is in the way, and down again.
    fn leap(self: *const Feet, from: V3, way: V3) ?V3 {
        const above = self.fly(from, .{ 0, self.stride.leap, 0 });
        if (above[1] - from[1] < self.stride.stair) return null;

        const over = self.fly(above, way * splat(leap_length));
        if (flat(over - from) < leap_length * 0.9) return null;
        return self.fallen(over);
    }

    /// The ground below. Nothing where it is too deep, and nothing where only what nobody sees would hold them.
    pub fn fallen(self: *const Feet, from: V3) ?V3 {
        const down = physics.slide(.{ .around = &self.around }, from, .{ 0, -deepest_drop / @as(f32, moment), 0 }, self.stride.size, 0, moment);
        if (!down.grounded) return null;

        const reach = self.stride.size[1] * 0.5 + self.stride.stair;
        const sees_ground = physics.ray(.{ .map = self.map }, down.position, .{ 0, -1, 0 }, reach) < reach;
        return if (sees_ground) down.position else null;
    }

    fn fly(self: *const Feet, from: V3, way: V3) V3 {
        return physics.slide(.{ .around = &self.around }, from, way / splat(moment), self.stride.size, 0, moment).position;
    }
};
