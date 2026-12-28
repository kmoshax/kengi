//! One step of somebody who finds out where a way leads.
const math = @import("math");
const physics = @import("physics");
const rotation = math.rotation;
const Region = @import("scene").Region;
const Solids = @import("scene").Solids;
const Around = @import("around.zig").Around;
const flat = @import("paths.zig").flat;
const V3 = math.V3;
const splat = math.splat;

/// How large somebody is, how high a stair may be, and how high they jump.
pub const Stride = extern struct { size: [3]f32, stair: f32, leap: f32 };

/// How somebody gets from one place to the next.
pub const Way = enum { walks, leaps, climbs };

pub const Arrival = struct { place: V3, way: Way };

pub const Feet = struct {
    map: Solids,
    stride: Stride,
    /// Where they climb up and down.
    ladders: []const Region = &.{},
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
    /// How far a ladder may reach above the floor that it leads to.
    const highest_edge = 1;
    /// What is around somebody is picked anew after so many metres.
    const leg = 1;
    /// Whoever walks on and is so far beside their way was pushed off it.
    const beside = 0.1;
    /// In seconds. How long something takes does not matter here.
    const moment = 0.05;

    pub const directions = [_]V3{
        .{ 1, 0, 0 },  .{ 0.7071, 0, 0.7071 },   .{ 0, 0, 1 },  .{ -0.7071, 0, 0.7071 },
        .{ -1, 0, 0 }, .{ -0.7071, 0, -0.7071 }, .{ 0, 0, -1 }, .{ 0.7071, 0, -0.7071 },
    };

    /// The one that comes nearest to the way between two places.
    pub fn directionTo(from: V3, to: V3) usize {
        var best: usize = 0;
        for (directions, 0..) |direction, number| {
            if (math.dot(direction, to - from) > math.dot(directions[best], to - from)) best = number;
        }
        return best;
    }

    /// Comes before any step from a place. Gives false where nobody can go on.
    pub fn stand(self: *Feet, at: V3) bool {
        const half = @as(V3, self.stride.size) * splat(0.5);
        const wide = leap_length + half[0] + 0.5;
        var low = at - V3{ wide, half[1] + deepest_drop + 0.5, wide };
        var high = at + V3{ wide, half[1] + self.stride.leap + 0.5, wide };
        for (self.ladders) |ladder| {
            const middle: V3 = ladder.middle;
            const reach = splat(@max(ladder.size[0], ladder.size[2])) * V3{ 1, 0, 1 } + V3{ 0, ladder.size[1] * 0.5 + 0.5, 0 };
            if (@reduce(.Or, middle - reach > high) or @reduce(.Or, middle + reach < low)) continue;
            low[1] = @min(low[1], middle[1] - reach[1]);
            high[1] = @max(high[1], middle[1] + reach[1] + self.stride.size[1]);
        }
        return self.around.find(self.map, low, high);
    }

    pub fn go(self: *const Feet, from: V3, direction: usize) ?Arrival {
        const way = directions[direction];
        const walked = self.walk(from, way * splat(apart));
        if (flat(walked - from) >= apart * enough) {
            if (self.fallen(walked)) |place| return .{ .place = place, .way = .walks };
            return .{ .place = self.climbDown(walked) orelse return null, .way = .climbs };
        }
        if (self.climbUp(walked, way)) |place| return .{ .place = place, .way = .climbs };
        const is_straight = direction % 2 == 0;
        if (!is_straight) return null;
        return .{ .place = self.leap(from, way) orelse return null, .way = .leaps };
    }

    /// Whether nothing but a step or two is between two places.
    pub fn canWalk(self: *const Feet, from: V3, to: V3) bool {
        const way = V3{ to[0] - from[0], 0, to[2] - from[2] };
        if (flat(way) < 0.05) return @abs(to[1] - from[1]) < self.stride.stair;
        const there = self.walk(from, way);
        return flat(there - to) < 0.1 and @abs(there[1] - to[1]) < self.stride.stair;
    }

    /// Whether one comes there by going straight on, however far it is.
    pub fn goesTo(self: *Feet, from: V3, to: V3) bool {
        if (!self.sees(from, to)) return false;

        const way = V3{ to[0] - from[0], 0, to[2] - from[2] };
        const legs = @ceil(flat(way) / leg);
        var place = from;
        var done: f32 = 0;
        while (done < legs) {
            if (!self.stand(place)) return false;
            done += 1;
            const next = from + way * splat(done / legs);
            place = self.walk(place, .{ next[0] - place[0], 0, next[2] - place[2] });
            if (flat(place - next) > beside) return false;
        }
        return @abs(place[1] - to[1]) < self.stride.stair;
    }

    /// Whether nothing is between two places.
    pub fn sees(self: *const Feet, from: V3, to: V3) bool {
        const far = math.length(to - from);
        return far < 0.05 or physics.ray(.{ .map = self.map }, from, (to - from) / splat(far), far) >= far;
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

    /// To whatever is beside the upper end of the ladder that they walk against, most of all to what is behind it.
    fn climbUp(self: *const Feet, from: V3, way: V3) ?V3 {
        const ladder = self.ladderAt(from) orelse return null;
        const turned = rotation.ofAngles(.{ .yaw = ladder.yaw });
        const ahead = rotation.turn(turned, .{ 0, 0, -1 });
        const right = rotation.turn(turned, .{ 1, 0, 0 });
        if (math.dot(ahead, way) < 0.7) return null;

        const middle = self.fly(from, right * splat(math.dot(@as(V3, ladder.middle) - from, right)));
        const rise = ladder.middle[1] + ladder.size[1] * 0.5 - self.feetOf(middle);
        const above = self.fly(middle, .{ 0, rise, 0 });
        if (above[1] - middle[1] < rise - self.stride.stair) return null;

        for ([_]V3{ ahead, right, -right, -ahead }) |side| {
            const over = self.walk(above, side * splat(leap_length));
            if (flat(over - above) < leap_length * 0.5) continue;
            const place = self.fallen(over) orelse continue;
            if (above[1] - place[1] < highest_edge) return place;
        }
        return null;
    }

    /// Whoever steps over the edge there holds on to the ladder.
    fn climbDown(self: *const Feet, from: V3) ?V3 {
        const ladder = self.ladderAt(from) orelse return null;
        const deep = self.feetOf(from) - (ladder.middle[1] - ladder.size[1] * 0.5) + self.stride.stair;
        const down = physics.slide(.{ .around = &self.around }, from, .{ 0, -deep / moment, 0 }, self.stride.size, 0, moment);
        return if (down.grounded) down.position else null;
    }

    fn ladderAt(self: *const Feet, from: V3) ?*const Region {
        const feet = V3{ from[0], self.feetOf(from), from[2] };
        for (self.ladders) |*ladder| if (ladder.holds(feet)) return ladder;
        return null;
    }

    fn feetOf(self: *const Feet, from: V3) f32 {
        return from[1] - self.stride.size[1] * 0.5;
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
