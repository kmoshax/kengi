const std = @import("std");
const math = @import("math.zig");
const V3 = math.V3;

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
    const smooth = inside * inside * (math.splat(3) - math.splat(2) * inside);

    // All corners at once. A program that is compiled for quick changes would take ten times as long for one after the other.
    const cell: @Vector(3, i32) = @intFromFloat(low);
    const near = sharesOf(smooth[0], is_right) * sharesOf(smooth[1], is_upper) * sharesOf(smooth[2], is_back);
    return @reduce(.Add, near * random(partOf(cell[0], 374761393, is_right) +% partOf(cell[1], 668265263, is_upper) +% partOf(cell[2], 1274126177, is_back)));
}

fn sharesOf(part: f32, is_far: @Vector(8, bool)) Shares {
    return @select(f32, is_far, @as(Shares, @splat(part)), @as(Shares, @splat(1 - part)));
}

fn partOf(cell: i32, factor: i32, is_far: @Vector(8, bool)) Corners {
    const near: u32 = @bitCast(cell *% factor);
    const far: u32 = @bitCast((cell +% 1) *% factor);
    return @select(u32, is_far, @as(Corners, @splat(far)), @as(Corners, @splat(near)));
}

fn random(mixed: Corners) Shares {
    var hash = (mixed ^ mixed >> @splat(13)) *% @as(Corners, @splat(1103515245));
    hash ^= hash >> @splat(16);
    return @as(Shares, @floatFromInt(hash & @as(Corners, @splat(0xffffff)))) / @as(Shares, @splat(0xffffff));
}
