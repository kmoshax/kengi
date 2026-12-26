//! Numbers with a direction, as the tailor calculates with them. Lists keep them with half as many digits, as files do.
const std = @import("std");

pub const V2 = @Vector(2, f64);
pub const V3 = @Vector(3, f64);

/// How a list keeps a place in space, and one on a picture.
pub const Point = [3]f32;
pub const Place = [2]f32;

pub const up: V3 = .{ 0, 1, 0 };

/// The same number in every direction.
pub fn all(value: f64) V3 {
    return @splat(value);
}

pub fn from(point: Point) V3 {
    return @as(@Vector(3, f32), point);
}

pub fn kept(vector: V3) Point {
    return @as(@Vector(3, f32), @floatCast(vector));
}

pub fn dot(a: V3, b: V3) f64 {
    return @reduce(.Add, a * b);
}

pub fn cross(a: V3, b: V3) V3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

pub fn length(vector: V3) f64 {
    return @sqrt(dot(vector, vector));
}

pub fn distance(a: V3, b: V3) f64 {
    return length(a - b);
}

pub fn unit(vector: V3) V3 {
    return vector * all(1 / length(vector));
}

pub fn middle(places: []const V3) V3 {
    var sum = all(0);
    for (places) |place| sum += place;
    return sum / all(@floatFromInt(places.len));
}

/// The corners of a triangle, each as much as its share.
pub fn blend(corners: [3]V3, shares: [3]f64) V3 {
    return corners[0] * all(shares[0]) + corners[1] * all(shares[1]) + corners[2] * all(shares[2]);
}

/// From 0 to 1 while `value` goes from the first to the second. It begins and ends gently.
pub fn smooth(begin: f64, end: f64, value: f64) f64 {
    const part = std.math.clamp((value - begin) / (end - begin), 0, 1);
    return part * part * (3 - 2 * part);
}

/// Through `b` and `c`, softly (Catmull and Rom, 1974).
pub fn curve(a: V2, b: V2, c: V2, d: V2, part: f64) V2 {
    const t: V2 = @splat(part);
    const two: V2 = @splat(2);
    const three: V2 = @splat(3);
    const four: V2 = @splat(4);
    const five: V2 = @splat(5);
    const half: V2 = @splat(0.5);
    return b + half * t * (c - a + t * (two * a - five * b + four * c - d + t * (three * (b - c) + d - a)));
}

pub fn float(count: anytype) f64 {
    return @floatFromInt(count);
}
