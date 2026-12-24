//! Uneven patches in several sizes, repeated every 64 units. All materials are made from this one picture.
const std = @import("std");

pub const size = 1024;
/// All levels together are never more than this.
pub const max_bytes = size * size * 4 / 3 + 16;

const smallest = 4;
/// How strong the patches of 16, 8 and 4 pixels are. The shader adds two finer ones the same way.
const weights = [_]f32{ 0.5, 0.3, 0.2 };
const largest_patch: usize = 16;

/// Fills `out` with the picture in full size, then half, and so on.
pub fn make(gpa: std.mem.Allocator, out: []u8) !struct { levels: u32, bytes: usize } {
    const picture = try gpa.alloc(f32, size * size);
    defer gpa.free(picture);
    @memset(picture, 0);
    var random = std.Random.DefaultPrng.init(7);
    for (weights, 0..) |weight, i| try addPatches(gpa, picture, random.random(), largest_patch >> @intCast(i), weight);

    var levels: u32 = 0;
    var written: usize = 0;
    var side: usize = size;
    while (side >= smallest) : (side /= 2) {
        if (side < size) halve(picture, side);
        for (picture[0 .. side * side], out[written..][0 .. side * side]) |value, *byte| {
            byte.* = @intFromFloat(std.math.clamp(value, 0, 1) * 255);
        }
        written += side * side;
        levels += 1;
    }
    return .{ .levels = levels, .bytes = written };
}

/// A random number every `patch` pixels, and a smooth way from each to the next.
fn addPatches(gpa: std.mem.Allocator, picture: []f32, random: std.Random, patch: usize, weight: f32) !void {
    const count = size / patch;
    const points = try gpa.alloc(f32, count * count);
    defer gpa.free(points);
    for (points) |*point| point.* = random.float(f32);

    for (0..size) |y| for (0..size) |x| {
        const left = x / patch;
        const right = (left + 1) % count;
        const top = y / patch * count;
        const bottom = (y / patch + 1) % count * count;

        const across = smoothPart(x % patch, patch);
        const above = std.math.lerp(points[top + left], points[top + right], across);
        const below = std.math.lerp(points[bottom + left], points[bottom + right], across);
        picture[y * size + x] += weight * std.math.lerp(above, below, smoothPart(y % patch, patch));
    };
}

/// From 0 to 1, slowly at both ends.
fn smoothPart(pixel: usize, patch: usize) f32 {
    const part = @as(f32, @floatFromInt(pixel)) / @as(f32, @floatFromInt(patch));
    return part * part * (3 - 2 * part);
}

/// Makes the picture `side` wide from one twice as wide. It is written over the front of that one, always behind what is still to be read.
fn halve(picture: []f32, side: usize) void {
    const old_side = side * 2;
    for (0..side) |y| for (0..side) |x| {
        const corner = y * 2 * old_side + x * 2;
        const below = corner + old_side;
        picture[y * side + x] = (picture[corner] + picture[corner + 1] + picture[below] + picture[below + 1]) * 0.25;
    };
}
