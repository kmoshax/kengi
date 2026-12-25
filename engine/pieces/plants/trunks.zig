//! What stops whoever walks and whatever flies: thick stems and rocks. Branches and bushes give way.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const plants = @import("plants.zig");
const layout = plants.layout;
const placeIn = @import("places.zig").placeIn;
const Rock = @import("stones.zig").Rock;
const V3 = math.V3;
const splat = math.splat;

/// Stems thinner than this give way.
const thinnest = 0.1;
/// Of a round stem, and of a rock.
const sides = layout.stone_sides;

pub const Trunks = struct {
    /// Nothing before anything grows.
    share: ?*const plants.Share = null,
    /// How high the ground is.
    ground: *const fn (x: f32, z: f32) f32 = undefined,

    pub fn near(self: Trunks, low: V3, high: V3, found: *physics.Near) void {
        const share = self.share orelse return;
        if (share.side == 0) return;
        const reach = widest(share) / 2;
        const first_x = squareOf(low[0] - reach);
        const last_x = squareOf(high[0] + reach);
        const last_z = squareOf(high[2] + reach);
        var z = squareOf(low[2] - reach);
        while (z <= last_z) : (z += 1) {
            var x = first_x;
            while (x <= last_x) : (x += 1) {
                const solid = self.solidIn(share, x, z, .feet) orelse continue;
                if (@reduce(.Or, solid.low > high) or @reduce(.Or, solid.high < low)) continue;
                found.addMadeShape(solid.low, solid.high, &solid.planes);
            }
        }
    }

    pub fn distance(self: Trunks, from: V3, direction: V3, reach: f32) ?f32 {
        const share = self.share orelse return null;
        if (share.side == 0) return null;
        // What stands in a square may reach out of it.
        const beyond: i32 = if (widest(share) / 2 > layout.margin * layout.square) 1 else 0;

        var nearest: ?f32 = null;
        var squares: math.Squares = .along(from, direction, 0, reach, layout.square);
        while (squares.next()) |square| {
            var z = square.z - beyond;
            while (z <= square.z + beyond) : (z += 1) {
                var x = square.x - beyond;
                while (x <= square.x + beyond) : (x += 1) {
                    const solid = self.solidIn(share, x, z, .rays) orelse continue;
                    const shape: physics.Shape = .{ .low = solid.low, .high = solid.high, .planes = &solid.planes };
                    nearest = physics.rayShape(from, direction, shape, nearest orelse reach) orelse continue;
                }
            }
            if (nearest) |far| if (far <= square.leaves) return far;
        }
        return nearest;
    }

    fn solidIn(self: Trunks, share: *const plants.Share, x: i32, z: i32, asker: Asker) ?Solid {
        const square = share.at(x, z);
        if (square.tree == 0) return null;

        const size = @as(f32, @floatFromInt(square.size)) / plants.size_parts;
        if (square.tree >= plants.first_stone) {
            const stone = &share.stones[square.tree - plants.first_stone];
            const rock: Rock = .init(stone, size, self.footIn(x, z), .{ x, z });
            return .{ .low = rock.low(), .high = rock.high(), .planes = rock.planes() };
        }

        const kind = &share.kinds[square.tree - 1];
        if (kind.girth * size < thinnest) return null;
        const stem: Stem = .{ .foot = self.footIn(x, z), .radius = kind.girth * size / 2, .height = kind.height * kind.stem_part * size };
        return stem.solidFor(asker);
    }

    fn footIn(self: Trunks, x: i32, z: i32) V3 {
        const place = placeIn(x, z);
        return .{ place[0], self.ground(place[0], place[1]), place[1] };
    }

    /// Of all that stand here.
    fn widest(share: *const plants.Share) f32 {
        var wide: f32 = 0;
        for (share.kinds[0..share.kind_count]) |kind| wide = @max(wide, kind.girth);
        for (share.stones[0..share.stone_count]) |stone| wide = @max(wide, stone.width);
        return wide * plants.most_size;
    }
};

fn squareOf(place: f32) i32 {
    return @intFromFloat(@floor(place / layout.square));
}

/// Feet need upright sides, or they would slide up a stem. Rays may know that it gets thinner.
const Asker = enum { feet, rays };

const Solid = struct { low: V3, high: V3, planes: [sides]physics.Plane };

const Stem = struct {
    foot: V3,
    radius: f32,
    height: f32,

    /// Its sides. They lean inward by `narrowing` for each metre up.
    fn planes(self: Stem, narrowing: f32) [sides]physics.Plane {
        var all: [sides]physics.Plane = undefined;
        for (&all, 0..) |*plane, number| {
            const angle = std.math.tau * @as(f32, @floatFromInt(number)) / sides;
            const outward: V3 = .{ @cos(angle), 0, @sin(angle) };
            const normal = math.normalize(outward + V3{ 0, narrowing, 0 });
            plane.* = .{ .normal = normal, .far = math.dot(normal, self.foot + outward * splat(self.radius)) };
        }
        return all;
    }

    fn solidFor(self: Stem, asker: Asker) Solid {
        const wide: V3 = .{ self.radius, 0, self.radius };
        const top = self.foot + wide + V3{ 0, self.height, 0 };
        return switch (asker) {
            .feet => .{ .low = self.foot - splat(self.radius), .high = top, .planes = self.planes(0) },
            // What is a little below the ground closes the gap on a slope.
            .rays => .{ .low = self.foot - wide - V3{ 0, 1, 0 }, .high = top, .planes = self.planes(self.radius / self.height) },
        };
    }
};
