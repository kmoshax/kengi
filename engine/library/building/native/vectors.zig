//! Numbers side by side, as exact as those of kaflang.
pub const V3 = @Vector(3, f64);
pub const V2 = @Vector(2, f64);

pub fn small(vector: V3) [3]f32 {
    return @as(@Vector(3, f32), @floatCast(vector));
}

pub fn all(value: f64) V3 {
    return @splat(value);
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

pub fn unit(vector: V3) V3 {
    return vector * all(1 / length(vector));
}
