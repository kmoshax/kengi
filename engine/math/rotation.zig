const std = @import("std");
const math = @import("math.zig");
const V3 = math.V3;

/// How something is turned: x, y, z, w.
pub const Q = @Vector(4, f32);
pub const none: Q = .{ 0, 0, 0, 1 };

pub fn mul(a: Q, b: Q) Q {
    return .{
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

/// The turn that undoes `q`.
pub fn back(q: Q) Q {
    return .{ -q[0], -q[1], -q[2], q[3] };
}

pub fn turn(q: Q, v: V3) V3 {
    const axis: V3 = .{ q[0], q[1], q[2] };
    const across = math.cross(axis, v) * math.splat(2);
    return v + across * math.splat(q[3]) + math.cross(axis, across);
}

pub fn about(axis: V3, angle: f32) Q {
    const half = axis * math.splat(@sin(angle * 0.5));
    return .{ half[0], half[1], half[2], @cos(angle * 0.5) };
}

pub fn rx(a: f32) Q {
    return about(.{ 1, 0, 0 }, a);
}

pub fn ry(a: f32) Q {
    return about(.{ 0, 1, 0 }, a);
}

pub fn rz(a: f32) Q {
    return about(.{ 0, 0, 1 }, a);
}

/// The short way round to an angle.
pub fn shortest(angle: f32) f32 {
    return @mod(angle + std.math.pi, 2 * std.math.pi) - std.math.pi;
}

/// The shortest turn from one direction to another. Both have length 1.
pub fn between(a: V3, b: V3) Q {
    const alike = math.dot(a, b);
    const opposite = alike < -0.99999;
    if (opposite) {
        const side = if (@abs(a[0]) < 0.9) math.cross(a, .{ 1, 0, 0 }) else math.cross(a, .{ 0, 1, 0 });
        return about(math.normalize(side), std.math.pi);
    }
    const axis = math.cross(a, b);
    return math.normalize(Q{ axis[0], axis[1], axis[2], 1 + alike });
}

/// The turn that brings x, y and z to these three, which are at right angles (Shepperd, 1978).
pub fn ofAxes(x: V3, y: V3, z: V3) Q {
    const all = x[0] + y[1] + z[2];
    if (all > 0) return math.normalize(Q{ y[2] - z[1], z[0] - x[2], x[1] - y[0], 1 + all });
    if (x[0] >= y[1] and x[0] >= z[2]) return math.normalize(Q{ 1 + x[0] - y[1] - z[2], x[1] + y[0], z[0] + x[2], y[2] - z[1] });
    if (y[1] >= z[2]) return math.normalize(Q{ x[1] + y[0], 1 + y[1] - x[0] - z[2], y[2] + z[1], z[0] - x[2] });
    return math.normalize(Q{ z[0] + x[2], y[2] + z[1], 1 + z[2] - x[0] - y[1], x[1] - y[0] });
}

/// Part of the way from `a` to `b`, the short way around.
pub fn mix(a: Q, b: Q, t: f32) Q {
    const near = if (math.dot(a, b) < 0) -b else b;
    return math.normalize(a + (near - a) * @as(Q, @splat(t)));
}

/// The same as three angles: to the left, up, and leaning to the left.
pub const Angles = struct { yaw: f32 = 0, pitch: f32 = 0, roll: f32 = 0 };

pub fn ofAngles(angles: Angles) Q {
    return mul(mul(ry(angles.yaw), rx(angles.pitch)), rz(angles.roll));
}

/// The way to the right, up and forward of whoever is turned like this.
pub fn axesOf(angles: Angles) struct { V3, V3, V3 } {
    const q = ofAngles(angles);
    return .{ turn(q, .{ 1, 0, 0 }), turn(q, .{ 0, 1, 0 }), turn(q, .{ 0, 0, -1 }) };
}

pub fn toAngles(q: Q) Angles {
    const ahead = turn(q, .{ 0, 0, -1 });
    const pitch = std.math.asin(math.clamp(ahead[1], -1, 1));
    const points_up = @abs(ahead[1]) > 0.99999;
    const yaw = if (points_up) 0 else std.math.atan2(-ahead[0], -ahead[2]);

    // Whatever the first two could not say exactly goes into the third.
    const right = turn(back(ofAngles(.{ .yaw = yaw, .pitch = pitch })), turn(q, .{ 1, 0, 0 }));
    return .{ .yaw = yaw, .pitch = pitch, .roll = std.math.atan2(right[1], right[0]) };
}

/// Where something is, how it is turned, and its size.
pub const Place = struct { q: Q = none, p: V3 = @splat(0), s: V3 = @splat(1) };

/// `b` seen from `a`, put where `a` is.
pub fn join(a: Place, b: Place) Place {
    return .{ .q = mul(a.q, b.q), .p = a.p + turn(a.q, a.s * b.p), .s = a.s * b.s };
}
