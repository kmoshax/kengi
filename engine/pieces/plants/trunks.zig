//! What stops whoever walks and whatever flies: only the wood of thick stems. Branches and bushes give way.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const plants = @import("plants.zig");
const layout = plants.layout;
const V3 = math.V3;
const splat = math.splat;

/// Stems thinner than this give way.
const thinnest = 0.1;
/// Of the round stem.
const sides = 8;

pub const Trunks = struct {
    /// Nothing before anything grows.
    share: ?*const plants.Share = null,
    /// How high the ground is.
    ground: *const fn (x: f32, z: f32) f32 = undefined,

    pub fn near(self: Trunks, low: V3, high: V3, found: *physics.Near) void {
        const share = self.share orelse return;
        const reach = thickest(share) / 2;
        const first_x = squareOf(low[0] - reach);
        const last_x = squareOf(high[0] + reach);
        const last_z = squareOf(high[2] + reach);
        var z = squareOf(low[2] - reach);
        while (z <= last_z) : (z += 1) {
            var x = first_x;
            while (x <= last_x) : (x += 1) {
                const stem = self.stemIn(share, x, z) orelse continue;
                const bottom = stem.foot - splat(stem.radius);
                const top = stem.foot + V3{ stem.radius, stem.height, stem.radius };
                if (@reduce(.Or, bottom > high) or @reduce(.Or, top < low)) continue;
                found.addMadeShape(bottom, top, &stem.planes(0));
            }
        }
    }

    pub fn distance(self: Trunks, from: V3, direction: V3, reach: f32) ?f32 {
        const share = self.share orelse return null;
        // A stem may reach out of its square.
        const beyond: i32 = if (thickest(share) / 2 > layout.margin * layout.square) 1 else 0;

        var nearest: ?f32 = null;
        var squares: math.Squares = .along(from, direction, 0, reach, layout.square);
        while (squares.next()) |square| {
            var z = square.z - beyond;
            while (z <= square.z + beyond) : (z += 1) {
                var x = square.x - beyond;
                while (x <= square.x + beyond) : (x += 1) {
                    const stem = self.stemIn(share, x, z) orelse continue;
                    const far = stem.distance(from, direction, nearest orelse reach) orelse continue;
                    nearest = far;
                }
            }
            if (nearest) |far| if (far <= square.leaves) return far;
        }
        return nearest;
    }

    fn stemIn(self: Trunks, share: *const plants.Share, x: i32, z: i32) ?Stem {
        const square = share.at(x, z);
        if (square.tree == 0) return null;

        const kind = &share.kinds[square.tree - 1];
        const size = @as(f32, @floatFromInt(square.size)) / plants.size_parts;
        if (kind.girth * size < thinnest) return null;

        const place = placeIn(x, z);
        return .{
            .foot = .{ place[0], self.ground(place[0], place[1]), place[1] },
            .radius = kind.girth * size / 2,
            .height = kind.height * kind.stem_part * size,
        };
    }

    /// Of all that grow here.
    fn thickest(share: *const plants.Share) f32 {
        var girth: f32 = 0;
        for (share.kinds[0..share.kind_count]) |kind| girth = @max(girth, kind.girth);
        return girth * plants.most_size;
    }
};

fn squareOf(place: f32) i32 {
    return @intFromFloat(@floor(place / layout.square));
}

const Pair = @Vector(2, f32);

/// Where in its square a tree stands. trees.slang does the same.
fn placeIn(x: i32, z: i32) Pair {
    const own = uneven(.{ @bitCast(x), @bitCast(z), 21 });
    const margin: Pair = @splat(layout.margin);
    const between: Pair = @splat(1 - 2 * layout.margin);
    const corner: Pair = .{ @floatFromInt(x), @floatFromInt(z) };
    return (corner + margin + between * own) * @as(Pair, @splat(layout.square));
}

/// Two uneven numbers from 0 to 1 for three whole ones, the same as in squares.slang, which names the source.
fn uneven(from: [3]u32) Pair {
    const Three = @Vector(3, u32);
    var seed = @as(Three, from) *% @as(Three, @splat(1664525)) +% @as(Three, @splat(1013904223));
    mix(&seed);
    seed ^= seed >> @splat(16);
    mix(&seed);
    const largest = 4294967296.0;
    return .{ @as(f32, @floatFromInt(seed[0])) / largest, @as(f32, @floatFromInt(seed[1])) / largest };
}

fn mix(seed: *@Vector(3, u32)) void {
    seed[0] +%= seed[1] *% seed[2];
    seed[1] +%= seed[2] *% seed[0];
    seed[2] +%= seed[0] *% seed[1];
}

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

    fn distance(self: Stem, from: V3, direction: V3, reach: f32) ?f32 {
        const wide: V3 = .{ self.radius, 0, self.radius };
        // What is a little below the ground closes the gap on a slope.
        const low = self.foot - wide - V3{ 0, 1, 0 };
        const high = self.foot + wide + V3{ 0, self.height, 0 };
        const narrowed = self.planes(self.radius / self.height);
        return physics.rayShape(from, direction, .{ .low = low, .high = high, .planes = &narrowed }, reach);
    }
};
