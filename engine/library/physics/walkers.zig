const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const V3 = math.V3;
const splat = math.splat;

/// Physics sees people a little thinner than they are, so that whoever only stands beside something does not move it.
const slimmer = 0.06;

/// Whoever used `slide` in this tick, as a part of the world that things bump into.
pub const Walkers = struct {
    boxes: [most]physics.Box = undefined,
    count: usize = 0,

    const most = 256;

    pub fn add(self: *Walkers, walk: engine.Walk) void {
        if (self.count == most) return;
        self.boxes[self.count] = .{ .center = walk.to, .size = @max(walk.size - splat(slimmer), splat(0.01)) };
        self.count += 1;
    }

    pub fn all(self: *const Walkers) []const physics.Box {
        return self.boxes[0..self.count];
    }

    pub fn near(self: *const Walkers, low: V3, high: V3, found: *physics.Near) void {
        for (self.all()) |box| {
            const half = @as(V3, box.size) * splat(0.5);
            const is_apart = @reduce(.Or, box.center - half > high) or @reduce(.Or, box.center + half < low);
            if (!is_apart) found.addBox(box);
        }
    }
};
