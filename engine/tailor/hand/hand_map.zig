//! A picture that lies over the skin of both hands and says, for each place, where a nail is (red), how deep a line folds the skin (green),
//! and how far tendons and veins raise it (blue). It shows the left hand, and the right one lies on it mirrored.
const std = @import("std");
const hot = @import("hot");
const make_human = @import("../scans/make_human.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Hand = @import("hand.zig").Hand;
const V2 = vectors.V2;
const V3 = vectors.V3;
const float = vectors.float;

pub const size = 1024;
pub const Pixel = [3]u8;

/// One of the left hand: where it is on the picture, and where in space.
pub const Triangle = struct { on: [3]V2, at: [3]V3, normals: [3]V3 };

pub const draw = hot.function("tailor.hand_map.draw", drawNow);

fn drawNow(hand: *const Hand, triangles: []const Triangle, pixels: []Pixel, helpers: together.Together) void {
    const drawing: Drawing = .{ .hand = hand, .triangles = triangles, .pixels = pixels };
    together.each(helpers, size, &drawing, Drawing.row);
}

const Drawing = struct {
    hand: *const Hand,
    triangles: []const Triangle,
    pixels: []Pixel,

    /// Skin goes on a little over its edge, so that smaller copies of the picture have nothing else in them there.
    const over = 3.0 / @as(comptime_float, size);

    fn row(self: *const Drawing, y: usize) void {
        const pixels = self.pixels[y * size ..][0..size];
        @memset(pixels, @splat(0));
        var known: [size]f64 = @splat(over);

        const height = (float(y) + 0.5) / size;
        for (self.triangles) |*triangle| {
            const low = @min(triangle.on[0], triangle.on[1], triangle.on[2]) - @as(V2, @splat(over));
            const high = @max(triangle.on[0], triangle.on[1], triangle.on[2]) + @as(V2, @splat(over));
            if (height < low[1] or height > high[1]) continue;

            const first: usize = @intFromFloat(std.math.clamp(@floor(low[0] * size), 0, size));
            const last: usize = @intFromFloat(std.math.clamp(@ceil(high[0] * size), 0, size));
            for (pixels[first..last], known[first..last], first..) |*pixel, *far, x| {
                const shares, const away = sharesAt(triangle, .{ (float(x) + 0.5) / size, height });
                if (away >= far.*) continue;
                far.* = away;
                pixel.* = self.pixelAt(vectors.blend(triangle.at, shares), vectors.unit(vectors.blend(triangle.normals, shares)));
            }
        }
    }

    fn pixelAt(self: *const Drawing, at: V3, normal: V3) Pixel {
        const marks = self.hand.marksAt(at, normal);
        return .{ inSteps(marks.nail), inSteps(marks.folded), inSteps(marks.raised) };
    }

    fn inSteps(share: f64) u8 {
        return @intFromFloat(@floor(std.math.clamp(share, 0, 1) * 255 + 0.5));
    }
};

/// How much of each corner is in a place, and how far that is outside of the triangle.
fn sharesAt(triangle: *const Triangle, place: V2) struct { [3]f64, f64 } {
    const a, const b, const c = triangle.on;
    const whole = turn(b - a, c - a);
    if (@abs(whole) < 1e-14) return .{ undefined, std.math.inf(f64) };

    const shares = [3]f64{ turn(b - place, c - place) / whole, turn(c - place, a - place) / whole, turn(a - place, b - place) / whole };
    if (@min(shares[0], shares[1], shares[2]) >= 0) return .{ shares, 0 };

    var inside: [3]f64 = undefined;
    for (&inside, shares) |*share, known| share.* = @max(known, 0);
    const sum = inside[0] + inside[1] + inside[2];
    for (&inside) |*share| share.* /= sum;
    const nearest = a * same(inside[0]) + b * same(inside[1]) + c * same(inside[2]);
    return .{ inside, @sqrt(@reduce(.Add, (place - nearest) * (place - nearest))) };
}

fn turn(a: V2, b: V2) f64 {
    return a[0] * b[1] - a[1] * b[0];
}

fn same(value: f64) V2 {
    return @splat(value);
}
