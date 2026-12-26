const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const V3 = math.V3;
const splat = math.splat;

/// The most light probes a grid may have.
pub const max_probes = 1 << 18;

/// Where the light probes stand: an even grid over the whole level.
pub const Grid = struct {
    count: [3]i32 = .{ 1, 1, 1 },
    spacing: f32 = 1,
    corner: V3 = @splat(0),
    /// Tells which world it was made for. The light starts over when it changes.
    level: u64 = 0,

    pub fn overBoxes(boxes: []const shaders.Box, level: u64) Grid {
        if (boxes.len == 0) return .{ .level = level };
        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        for (boxes) |box| {
            const half = @as(V3, box.size) * splat(0.5);
            low = @min(low, @as(V3, box.center) - half);
            high = @max(high, @as(V3, box.center) + half);
        }

        const room_on_top = 2;
        high[1] += room_on_top;
        return between(low, high, level);
    }

    /// Between two corners, as fine as the number of probes allows.
    pub fn between(low: V3, high: V3, level: u64) Grid {
        var self: Grid = .{ .level = level };
        while (true) : (self.spacing *= 1.15) {
            const needed: @Vector(3, i32) = @intFromFloat(@ceil((high - low) / splat(self.spacing)));
            self.count = @max(needed, @as(@Vector(3, i32), @splat(1)));
            if (@as(i64, self.count[0]) * self.count[1] * self.count[2] <= max_probes) break;
        }

        const count: V3 = @floatFromInt(@as(@Vector(3, i32), self.count));
        const middle = (low + high) * splat(0.5);
        self.corner = middle - (count - splat(1)) * splat(0.5 * self.spacing);
        return self;
    }

    /// The first probe in each direction, for an eye that moves through a world of this height. Moves in whole steps.
    pub fn firstNear(self: Grid, eye: V3, world_height: i32) [3]i32 {
        var first: [3]i32 = self.cellAt(eye) - @divTrunc(@as(@Vector(3, i32), self.count), @as(@Vector(3, i32), @splat(2)));

        const highest = @max(0, @divTrunc(world_height, 2) - self.count[1]);
        first[1] = std.math.clamp(first[1], 0, highest);
        return first;
    }

    /// The probe at or before a place in each direction, also where none stands.
    pub fn cellAt(self: Grid, place: V3) @Vector(3, i32) {
        const steps = std.math.clamp((place - self.corner) / splat(self.spacing), splat(-1e6), splat(1e6));
        return @intFromFloat(@floor(steps));
    }

    /// Only every so many-th probe in each direction.
    pub fn every(self: Grid, step: i32) Grid {
        const count: @Vector(3, i32) = self.count;
        const steps: @Vector(3, i32) = @splat(step);
        var fewer = self;
        fewer.count = @divTrunc(count + steps - @as(@Vector(3, i32), @splat(1)), steps);
        fewer.spacing *= @floatFromInt(step);
        return fewer;
    }

    pub fn total(self: Grid) u32 {
        return @intCast(self.count[0] * self.count[1] * self.count[2]);
    }
};
