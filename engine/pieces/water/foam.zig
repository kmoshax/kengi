//! A picture of foam that dissolves: round holes open one after the other and grow until only thin threads are left between them. How
//! bright a place is says how long foam stays there, so whoever knows how much is left finds it by asking for all that is brighter
//! than the rest.
const std = @import("std");
const hot = @import("hot");

pub const size = 1024;
/// All levels together are never more than this.
pub const max_bytes = size * size * 4 / 3 + 16;
const smallest = 4;

const hole_count = 1100;
/// Pixels that a hole grows until all foam is gone. Few are large.
const smallest_hole = 14;
const largest_hole = 150;

pub const Made = struct { levels: u32, bytes: usize };

/// Fills `out` with the picture in full size, then half, and so on.
pub const make = hot.function("foam.make", makeNow);

fn makeNow(gpa: std.mem.Allocator, out: []u8) std.mem.Allocator.Error!Made {
    const picture = try gpa.alloc(f32, size * size);
    defer gpa.free(picture);
    var random: std.Random.DefaultPrng = .init(23);
    openHoles(picture, random.random());
    spreadEvenly(picture);

    var levels: u32 = 0;
    var written: usize = 0;
    var side: usize = size;
    while (side >= smallest) : (side /= 2) {
        if (side < size) halve(picture, side);
        for (picture[0 .. side * side], out[written..][0 .. side * side]) |value, *byte| byte.* = @intFromFloat(value * 255);
        written += side * side;
        levels += 1;
    }
    return .{ .levels = levels, .bytes = written };
}

/// Every place gets the time, from 0 to 1, at which the first hole reaches it.
fn openHoles(picture: []f32, random: std.Random) void {
    @memset(picture, 1);
    for (0..hole_count) |_| {
        const share = random.float(f32);
        const grows = smallest_hole + (largest_hole - smallest_hole) * share * share * share * share;
        const hole: Hole = .{
            .middle = .{ random.float(f32) * size, random.float(f32) * size },
            .opens = random.float(f32) * 0.75,
            .grows = grows,
            .corners = random.intRangeAtMost(u32, 2, 4),
            .turn = random.float(f32) * std.math.tau,
        };
        hole.open(picture);
    }
}

const Hole = struct {
    middle: [2]f32,
    /// When it is only a point, and how many pixels it gets wider until the end.
    opens: f32,
    grows: f32,
    /// None is quite round.
    corners: u32,
    turn: f32,

    fn open(self: Hole, picture: []f32) void {
        const reach: i32 = @intFromFloat(self.grows * (1 - self.opens) * 1.3 + 1);
        const middle = [2]i32{ @intFromFloat(self.middle[0]), @intFromFloat(self.middle[1]) };
        var y = -reach;
        while (y <= reach) : (y += 1) {
            var x = -reach;
            while (x <= reach) : (x += 1) {
                const column: usize = @intCast(@mod(middle[0] + x, size));
                const row: usize = @intCast(@mod(middle[1] + y, size));
                const at = &picture[row * size + column];
                at.* = @min(at.*, self.reaches(@floatFromInt(x), @floatFromInt(y)));
            }
        }
    }

    /// When it is as wide as this.
    fn reaches(self: Hole, x: f32, y: f32) f32 {
        const angle = std.math.atan2(y, x);
        const bent = 1 + 0.22 * @sin(angle * @as(f32, @floatFromInt(self.corners)) + self.turn);
        return self.opens + @sqrt(x * x + y * y) * bent / self.grows;
    }
};

/// Afterwards every brightness is as frequent as any other, so that half of the picture is brighter than a half.
fn spreadEvenly(picture: []f32) void {
    const steps = 4096;
    var below: [steps + 1]u32 = @splat(0);
    for (picture) |value| below[stepOf(value) + 1] += 1;
    for (below[1..], 0..) |*count, step| count.* += below[step];
    for (picture) |*value| value.* = @as(f32, @floatFromInt(below[stepOf(value.*)])) / (size * size);
}

fn stepOf(value: f32) usize {
    return @intFromFloat(std.math.clamp(value, 0, 0.9999) * 4096);
}

/// Makes the picture `side` wide from one twice as wide, over the front of that one.
fn halve(picture: []f32, side: usize) void {
    const old_side = side * 2;
    for (0..side) |y| for (0..side) |x| {
        const corner = y * 2 * old_side + x * 2;
        const below = corner + old_side;
        picture[y * side + x] = (picture[corner] + picture[corner + 1] + picture[below] + picture[below + 1]) * 0.25;
    };
}
