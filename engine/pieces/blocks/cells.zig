//! The whole blocks around whoever asks, for walking and for rays.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const parts = @import("parts.zig");
const Kind = @import("layout.zig").Kind;
const Key = parts.Key;
const Run = parts.Run;
const Share = @import("blocks.zig").Share;
const furthest = @import("changes.zig").furthest;
const V3 = math.V3;

pub const Cells = struct {
    /// In blocks. Zero when there is no such world.
    height: i32 = 0,
    share: *Share = undefined,
    kinds: [*]const Kind = undefined,
    /// Makes a part that is not at hand. Whoever cannot make one wishes for it, and sees air until it is there.
    make: ?*const fn (Key) void = null,

    fn isEmpty(self: Cells) bool {
        return self.height == 0;
    }

    pub fn holds(self: Cells, x: i32, y: i32, z: i32) bool {
        return y >= 0 and y < self.height and @abs(x) < furthest and @abs(z) < furthest;
    }

    /// The runs above one place. Empty where nobody knows them yet.
    fn column(self: Cells, x: i32, z: i32) []const Run {
        const key: Key = .at(0, x, z);
        const store = &self.share.store;
        const slot = store.find(key) orelse made: {
            const make = self.make orelse {
                self.share.wish(.{ .key = key });
                return &.{};
            };
            make(key);
            break :made store.find(key).?;
        };
        store.used[slot] = store.now;
        return store.parts[slot].column(@mod(x, parts.wide), @mod(z, parts.wide));
    }

    /// Outside the world everything is air.
    pub fn get(self: Cells, x: i32, y: i32, z: i32) u8 {
        return if (self.holds(x, y, z)) parts.kindAt(self.column(x, z), y) else 0;
    }

    /// Which block a point is in.
    pub fn place(_: Cells, point: V3) [3]i32 {
        const inside = std.math.clamp(point, math.splat(-furthest), math.splat(furthest));
        return @as(@Vector(3, i32), @intFromFloat(@floor(inside)));
    }

    pub fn middle(_: Cells, at: [3]i32) V3 {
        return V3{ @floatFromInt(at[0]), @floatFromInt(at[1]), @floatFromInt(at[2]) } + math.splat(0.5);
    }

    /// Every block between two corners that stops what moves. Nobody falls out of the world.
    pub fn near(self: Cells, low: V3, high: V3, found: *physics.Near) void {
        if (self.isEmpty()) return;
        const first = self.place(low);
        const last = self.place(high);

        var x = first[0];
        while (x <= last[0]) : (x += 1) {
            var z = first[2];
            while (z <= last[2]) : (z += 1) {
                const runs = self.column(x, z);
                var y = first[1];
                while (y <= last[1]) : (y += 1) {
                    const is_wall = y < 0 or self.isSolid(parts.kindAt(runs, y));
                    if (is_wall) found.addBox(.{ .center = self.middle(.{ x, y, z }), .size = .{ 1, 1, 1 } });
                }
            }
        }
    }

    pub fn distance(self: Cells, from: V3, direction: V3, reach: f32) ?f32 {
        if (self.isEmpty()) return null;
        const hit = self.ray(from, direction, reach) orelse return null;
        return hit.far;
    }

    /// Below the water there are caves, and holes that somebody dug.
    pub fn isDry(self: Cells, point: V3) bool {
        const x, const y, const z = self.place(point);
        if (!self.holds(x, y, z)) return false;
        const runs = self.column(x, z);
        return runs.len > 0 and parts.kindAt(runs, y) == 0;
    }

    pub const Hit = struct {
        far: f32,
        at: [3]i32,
        /// The block the ray was in before it.
        before: [3]i32,
    };

    /// The first solid block along a ray: goes from one block to the next.
    pub fn ray(self: Cells, from: V3, direction: V3, reach: f32) ?Hit {
        const start: [3]f32 = from;
        const way: [3]f32 = direction;

        // How far along the ray the next border is on each axis, and how far apart borders are.
        var next: [3]f32 = @splat(std.math.inf(f32));
        var between: [3]f32 = @splat(std.math.inf(f32));
        for (0..3) |axis| {
            if (@abs(way[axis]) < 1e-9) continue;
            const inside = start[axis] - @floor(start[axis]);
            const to_border = if (way[axis] > 0) 1 - inside else inside;
            between[axis] = 1 / @abs(way[axis]);
            next[axis] = to_border * between[axis];
        }

        var at = self.place(from);
        var before = at;
        var far: f32 = 0;
        var runs = self.column(at[0], at[2]);
        while (far <= reach) {
            if (self.isSolid(if (at[1] < 0) 0 else parts.kindAt(runs, at[1]))) return .{ .far = far, .at = at, .before = before };

            const axis: usize = if (next[0] < next[1] and next[0] < next[2]) 0 else if (next[1] < next[2]) 1 else 2;
            before = at;
            far = next[axis];
            next[axis] += between[axis];
            at[axis] += if (way[axis] > 0) 1 else -1;
            if (axis != 1 and far <= reach) runs = self.column(at[0], at[2]);
        }
        return null;
    }

    fn isSolid(self: Cells, kind: u8) bool {
        return kind != 0 and self.kinds[kind].solid();
    }
};
