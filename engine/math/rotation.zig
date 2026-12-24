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

/// Part of the way from `a` to `b`, the short way around.
pub fn mix(a: Q, b: Q, t: f32) Q {
    const near = if (math.dot(a, b) < 0) -b else b;
    return math.normalize(a + (near - a) * @as(Q, @splat(t)));
}

/// Where something is, how it is turned, and its size.
pub const Place = struct { q: Q = none, p: V3 = @splat(0), s: V3 = @splat(1) };

/// `b` seen from `a`, put where `a` is.
pub fn join(a: Place, b: Place) Place {
    return .{ .q = mul(a.q, b.q), .p = a.p + turn(a.q, a.s * b.p), .s = a.s * b.s };
}
