const math = @import("math.zig");
const V3 = math.V3;

/// So many can be on each other.
pub const most_octaves = 8;

/// One number for each corner of a cube.
const Corners = @Vector(8, u32);
const Shares = @Vector(8, f32);
const is_right: @Vector(8, bool) = .{ false, true, false, true, false, true, false, true };
const is_upper: @Vector(8, bool) = .{ false, false, true, true, false, false, true, true };
const is_back: @Vector(8, bool) = .{ false, false, false, false, true, true, true, true };

/// Smooth random hills from 0 to 1, always the same for the same point. One hill is about one unit wide.
pub fn noise(point: V3) f32 {
    const low = @floor(point);
    const inside = point - low;
    const smooth = inside * inside * (math.splat(3) - inside - inside);

    // All corners at once. A program that is compiled for quick changes would take ten times as long for one after the other.
    const cell: @Vector(3, i32) = @intFromFloat(low);
    const shares = sharesOf(smooth[0], is_right) * sharesOf(smooth[1], is_upper) * sharesOf(smooth[2], is_back);
    return @reduce(.Add, shares * random(8, cellsOf(cell[0], is_right), cellsOf(cell[1], is_upper), cellsOf(cell[2], is_back)));
}

fn sharesOf(part: f32, is_far: @Vector(8, bool)) Shares {
    return @select(f32, is_far, @as(Shares, @splat(part)), @as(Shares, @splat(1 - part)));
}

fn cellsOf(near: i32, is_far: @Vector(8, bool)) Corners {
    const far = near +% 1;
    return @select(u32, is_far, @as(Corners, @splat(@bitCast(far))), @as(Corners, @splat(@bitCast(near))));
}

/// The same with smaller hills on them. Each octave is half as wide and half as high as the one before, and turned to the side, so
/// that nothing lies in rows.
pub fn roughNoise(point: V3, octaves: u32) f32 {
    var x: [most_octaves]f32 = undefined;
    var y: [most_octaves]f32 = undefined;
    var z: [most_octaves]f32 = undefined;
    var shares: [most_octaves]f32 = @splat(0);

    var next = point;
    var share: f32 = 1;
    for (0..most_octaves) |octave| {
        const now = next;
        x[octave], y[octave], z[octave] = now;
        next = .{ now[0] * 1.6 - now[2] * 1.2, now[1] + 1, now[0] * 1.2 + now[2] * 1.6 };
        if (octave < octaves) shares[octave] = share;
        share /= 2;
    }
    const all: @Vector(most_octaves, f32) = shares;
    return @reduce(.Add, hills(most_octaves, x, y, z) * all) / @reduce(.Add, all);
}

/// At several points at once, which takes hardly longer than at one.
fn hills(comptime count: usize, x: @Vector(count, f32), y: @Vector(count, f32), z: @Vector(count, f32)) @Vector(count, f32) {
    const across: Between(count) = .find(x);
    const up: Between(count) = .find(y);
    const along: Between(count) = .find(z);

    var sum: @Vector(count, f32) = @splat(0);
    inline for (0..8) |corner| {
        const right = corner & 1;
        const above = corner >> 1 & 1;
        const behind = corner >> 2;
        const share = across.shareOf(right) * up.shareOf(above) * along.shareOf(behind);
        sum += share * random(count, across.cell(right), up.cell(above), along.cell(behind));
    }
    return sum;
}

/// The two whole numbers around each value, and how much each of them counts.
fn Between(comptime count: usize) type {
    return struct {
        low: @Vector(count, i32),
        smooth: @Vector(count, f32),

        const Self = @This();

        inline fn find(values: @Vector(count, f32)) Self {
            const low = @floor(values);
            const inside = values - low;
            const three: @Vector(count, f32) = @splat(3);
            return .{ .low = @intFromFloat(low), .smooth = inside * inside * (three - inside - inside) };
        }

        inline fn cell(self: Self, comptime step: u1) @Vector(count, u32) {
            return @bitCast(self.low +% @as(@Vector(count, i32), @splat(step)));
        }

        inline fn shareOf(self: Self, comptime step: u1) @Vector(count, f32) {
            return if (step == 1) self.smooth else @as(@Vector(count, f32), @splat(1)) - self.smooth;
        }
    };
}

inline fn random(comptime count: usize, x: @Vector(count, u32), y: @Vector(count, u32), z: @Vector(count, u32)) @Vector(count, f32) {
    const Hash = @Vector(count, u32);
    const Shift = @Vector(count, u5);
    var hash = x *% @as(Hash, @splat(374761393)) +% y *% @as(Hash, @splat(668265263)) +% z *% @as(Hash, @splat(1274126177));
    hash = (hash ^ hash >> @as(Shift, @splat(13))) *% @as(Hash, @splat(1103515245));
    hash ^= hash >> @as(Shift, @splat(16));

    const most = 0xffffff;
    const part: @Vector(count, f32) = @floatFromInt(hash & @as(Hash, @splat(most)));
    return part / @as(@Vector(count, f32), @splat(most));
}
