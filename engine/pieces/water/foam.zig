//! A picture of foam: thin walls around large holes, with smaller holes in the walls. How bright a place is says how long it stays while
//! foam dissolves, so whoever knows how much foam there is finds its lace by asking for all that is brighter than the rest.
const std = @import("std");

pub const size = 1024;
/// All levels together are never more than this.
pub const max_bytes = size * size * 4 / 3 + 16;
const smallest = 4;

/// So many holes fit along one side, and so much each size counts.
const sizes = [_]struct { holes: usize, share: f32 }{
    .{ .holes = 11, .share = 0.5 },
    .{ .holes = 29, .share = 0.32 },
    .{ .holes = 83, .share = 0.18 },
};

/// Fills `out` with the picture in full size, then half, and so on.
pub fn make(gpa: std.mem.Allocator, out: []u8) !struct { levels: u32, bytes: usize } {
    const picture = try gpa.alloc(f32, size * size);
    defer gpa.free(picture);
    @memset(picture, 0);
    var random: std.Random.DefaultPrng = .init(23);
    const bends: Bends = .init(random.random());
    for (sizes) |one| try addWalls(gpa, picture, random.random(), one.holes, one.share, bends);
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

/// A few waves across the picture that pull holes long and press them together.
const Bends = struct {
    const count = 14;

    /// Whole waves along x and y, where each begins, and how many pixels it pulls along x and y.
    turns: [count][2]f32,
    starts: [count]f32,
    pulls: [count][2]f32,

    fn init(random: std.Random) Bends {
        var self: Bends = undefined;
        for (&self.turns, &self.starts, &self.pulls, 0..) |*turns, *start, *pull, number| {
            const most: i32 = @intCast(1 + number);
            turns.* = .{ @floatFromInt(random.intRangeAtMost(i32, -most, most)), @floatFromInt(random.intRangeAtMost(i32, -most, most)) };
            start.* = random.float(f32) * std.math.tau;
            const far = 44 / @as(f32, @floatFromInt(most));
            pull.* = .{ (random.float(f32) * 2 - 1) * far, (random.float(f32) * 2 - 1) * far };
        }
        return self;
    }

    fn at(self: *const Bends, x: usize, y: usize) [2]f32 {
        const place = [2]f32{ @as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5 };
        var bent = place;
        for (self.turns, self.starts, self.pulls) |turns, start, pull| {
            const wave = @sin((turns[0] * place[0] + turns[1] * place[1]) * std.math.tau / size + start);
            bent[0] += pull[0] * wave;
            bent[1] += pull[1] * wave;
        }
        return bent;
    }
};

/// Bright halfway between the two nearest of many points, and dark around each of them (Worley).
fn addWalls(gpa: std.mem.Allocator, picture: []f32, random: std.Random, holes: usize, share: f32, bends: Bends) !void {
    const points = try gpa.alloc([2]f32, holes * holes);
    defer gpa.free(points);
    for (points) |*point| point.* = .{ random.float(f32), random.float(f32) };

    const scale = @as(f32, @floatFromInt(holes)) / size;
    for (0..size) |y| for (0..size) |x| {
        const bent = bends.at(x, y);
        const place = [2]f32{ @mod(bent[0], size) * scale, @mod(bent[1], size) * scale };
        const column = @min(holes - 1, @as(usize, @intFromFloat(place[0])));
        const row = @min(holes - 1, @as(usize, @intFromFloat(place[1])));
        var nearest = std.math.inf(f32);
        var second = std.math.inf(f32);
        for (0..3) |down| for (0..3) |right| {
            const point = points[(row + holes + down - 1) % holes * holes + (column + holes + right - 1) % holes];
            const across = @as(f32, @floatFromInt(column + right)) - 1 + point[0] - place[0];
            const along = @as(f32, @floatFromInt(row + down)) - 1 + point[1] - place[1];
            const far = @sqrt(across * across + along * along);
            if (far < nearest) {
                second = nearest;
                nearest = far;
            } else second = @min(second, far);
        };
        const from_wall = @min(second - nearest, 1);
        picture[y * size + x] += share * (1 - from_wall) * (1 - from_wall);
    };
}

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
