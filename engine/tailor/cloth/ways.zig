//! Lines through a body around which clothes go. Each knows for every place on a sheet where to look for the skin from, and the other way
//! around: which place on the sheet a point in space belongs to.
const std = @import("std");
const vectors = @import("../vectors.zig");
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const distance = vectors.distance;
const dot = vectors.dot;
const length = vectors.length;
const unit = vectors.unit;

pub const Look = struct {
    /// On the line.
    from: V3,
    /// Away from it.
    way: V3,

    pub fn at(self: Look, far: f64) V3 {
        return self.from + self.way * all(far);
    }
};

pub const Spot = struct {
    /// Metres along the line.
    along: f64,
    /// From 0 to 1. It begins in front, and goes to the left of the body.
    around: f64,
};

pub const Way = union(enum) {
    limb: Limb,
    trunk: Trunk,
    upright: Upright,

    pub fn long(self: *const Way) f64 {
        return switch (self.*) {
            inline else => |*way| way.long,
        };
    }

    pub fn look(self: *const Way, along: f64, around: f64) Look {
        return switch (self.*) {
            inline else => |*way| way.look(along, around * 2 * std.math.pi),
        };
    }

    pub fn spot(self: *const Way, at: V3) Spot {
        return switch (self.*) {
            inline else => |*way| way.spot(at),
        };
    }

    /// How far along it something is that is so high.
    pub fn alongTo(self: *const Way, height: f64) f64 {
        // Nearer with each step, because a leg does not go straight down.
        var along = self.long() / 2;
        for (0..8) |_| along += self.look(along, 0).from[1] - height;
        return along;
    }
};

/// Through joints, along straight bones. A ring begins at `front`.
pub const Limb = struct {
    bones: [most]Bone,
    count: usize,
    front: V3,
    long: f64,

    pub const most = 2;
    const Bone = struct {
        from: V3,
        way: V3,
        long: f64,
        /// How far along the limb it begins.
        begin: f64,

        fn at(self: Bone, along: f64) V3 {
            return self.from + self.way * all(along - self.begin);
        }
    };

    /// So much before and after a joint the rings turn from one bone to the next.
    const soft = 0.08;

    pub fn init(joints: []const V3, front: V3) Limb {
        var self: Limb = .{ .bones = undefined, .count = joints.len - 1, .front = front, .long = 0 };
        for (self.bones[0..self.count], joints[0 .. joints.len - 1], joints[1..]) |*bone, from, to| {
            bone.* = .{ .from = from, .way = unit(to - from), .long = distance(to, from), .begin = self.long };
            self.long += bone.long;
        }
        return self;
    }

    fn look(self: *const Limb, along: f64, angle: f64) Look {
        const axes = self.axesAt(along);
        return .{ .from = self.placeAt(along), .way = axes.ahead * all(@cos(angle)) + axes.aside * all(@sin(angle)) };
    }

    fn spot(self: *const Limb, at: V3) Spot {
        var along = self.nearest(at);
        // Near a joint the rings are turned, which moves a point to another one.
        for (0..12) |_| along += dot(at - self.placeAt(along), self.wayAt(along)) * 0.6;

        const axes = self.axesAt(along);
        const out = at - self.placeAt(along);
        return .{ .along = along, .around = turnOf(dot(out, axes.aside), dot(out, axes.ahead)) };
    }

    /// The first and the last bone go on beyond their ends.
    fn nearest(self: *const Limb, at: V3) f64 {
        var along: f64 = 0;
        var least = std.math.inf(f64);
        for (self.bones[0..self.count], 0..) |bone, i| {
            var on = dot(at - bone.from, bone.way);
            if (i > 0) on = @max(on, 0);
            if (i + 1 < self.count) on = @min(on, bone.long);
            const far = distance(at, bone.from + bone.way * all(on));
            if (far >= least) continue;
            least = far;
            along = bone.begin + on;
        }
        return along;
    }

    fn wayAt(self: *const Limb, along: f64) V3 {
        var way = self.bones[0].way;
        for (self.bones[1..self.count]) |bone| {
            const share = std.math.clamp((along - bone.begin + soft) / (2 * soft), 0, 1);
            way = unit(way * all(1 - share) + bone.way * all(share));
        }
        return way;
    }

    fn placeAt(self: *const Limb, along: f64) V3 {
        var i = self.count - 1;
        while (i > 0 and along < self.bones[i].begin) i -= 1;
        return self.bones[i].at(along);
    }

    fn axesAt(self: *const Limb, along: f64) struct { ahead: V3, aside: V3 } {
        const way = self.wayAt(along);
        const ahead = unit(self.front - way * all(dot(self.front, way)));
        return .{ .ahead = ahead, .aside = cross(ahead, way) };
    }
};

/// Around a trunk, from the collar down. Over the shoulders the rays fan out from one point in the chest.
pub const Trunk = struct {
    collar: Collar,
    chest: V3,
    /// So far along are the shoulders. From there on it goes straight down.
    cap: f64,
    long: f64,

    /// A ring around the neck. In front it is lower by `tilt` for each metre ahead.
    pub const Collar = struct { at: V3, wide: f64, tilt: f64 };

    pub fn init(collar: Collar, chest: V3, hem: f64) Trunk {
        // As if the shoulders were so far away.
        const usual = 0.19;
        var self: Trunk = .{ .collar = collar, .chest = chest, .cap = undefined, .long = undefined };
        self.cap = usual * self.steepest(0.5 * std.math.pi);
        self.long = self.cap + chest[1] - hem;
        return self;
    }

    /// How far up one looks from the chest to the collar.
    fn steepest(self: *const Trunk, angle: f64) f64 {
        const ahead = @cos(angle) * self.collar.wide;
        const goal = self.collar.at + V3{ @sin(angle) * self.collar.wide, -self.collar.tilt * ahead, ahead };
        const way = goal - self.chest;
        return std.math.atan2(way[1], flatLength(way));
    }

    fn look(self: *const Trunk, along: f64, angle: f64) Look {
        const flat: V3 = .{ @sin(angle), 0, @cos(angle) };
        if (along >= self.cap) return .{ .from = self.chest - V3{ 0, along - self.cap, 0 }, .way = flat };
        const up = self.steepest(angle) * (1 - along / self.cap);
        return .{ .from = self.chest, .way = flat * all(@cos(up)) + V3{ 0, @sin(up), 0 } };
    }

    fn spot(self: *const Trunk, at: V3) Spot {
        const way = at - self.chest;
        const around = turnOf(way[0], way[2]);
        if (way[1] <= 0) return .{ .along = self.cap - way[1], .around = around };
        const up = std.math.atan2(way[1], flatLength(way));
        return .{ .along = self.cap * (1 - up / self.steepest(around * 2 * std.math.pi)), .around = around };
    }
};

/// Straight down from `top`. Its rings lie flat, and below so much they have their middle over `foot`.
pub const Upright = struct {
    top: V3,
    foot: V3,
    /// Between these heights it goes over from one to the other.
    from: f64,
    to: f64,
    long: f64,

    pub fn middleAt(self: *const Upright, height: f64) V3 {
        const share = vectors.smooth(self.from, self.to, height);
        return .{ self.top[0], height, self.top[2] + (self.foot[2] - self.top[2]) * share };
    }

    fn look(self: *const Upright, along: f64, angle: f64) Look {
        return .{ .from = self.middleAt(self.top[1] - along), .way = .{ @sin(angle), 0, @cos(angle) } };
    }

    fn spot(self: *const Upright, at: V3) Spot {
        const out = at - self.middleAt(at[1]);
        return .{ .along = self.top[1] - at[1], .around = turnOf(out[0], out[2]) };
    }
};

fn flatLength(way: V3) f64 {
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}

fn turnOf(aside: f64, ahead: f64) f64 {
    const turn = std.math.atan2(aside, ahead) / (2 * std.math.pi);
    return if (turn < 0) turn + 1 else turn;
}
