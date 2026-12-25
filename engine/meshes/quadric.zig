//! How far a point is from many planes at once (Garland and Heckbert, "Surface Simplification Using Quadric Error Metrics", 1997).
pub const D3 = @Vector(3, f64);

pub const Quadric = struct {
    /// The square of the distance is a polynomial. These are its factors: xx yy zz, xy yz zx, x y z, and what is left.
    squares: D3 = @splat(0),
    pairs: D3 = @splat(0),
    singles: D3 = @splat(0),
    rest: f64 = 0,
    /// How much area the planes stand for.
    area: f64 = 0,

    /// `normal` has length 1.
    pub fn plane(normal: D3, through: D3, weight: f64) Quadric {
        const away = -dot(normal, through);
        const weighted = normal * splat(weight);
        return .{
            .squares = weighted * normal,
            .pairs = weighted * D3{ normal[1], normal[2], normal[0] },
            .singles = weighted * splat(away),
            .rest = weight * away * away,
        };
    }

    pub fn plus(self: Quadric, other: Quadric) Quadric {
        return .{
            .squares = self.squares + other.squares,
            .pairs = self.pairs + other.pairs,
            .singles = self.singles + other.singles,
            .rest = self.rest + other.rest,
            .area = self.area + other.area,
        };
    }

    /// The square of the mean distance.
    pub fn at(self: Quadric, point: D3) f64 {
        const turned: D3 = .{ point[1], point[2], point[0] };
        const sum = dot(self.squares, point * point) + 2 * dot(self.pairs, point * turned) + 2 * dot(self.singles, point) + self.rest;
        return if (self.area > 0) @max(sum, 0) / self.area else 0;
    }
};

pub fn splat(value: f64) D3 {
    return @splat(value);
}

pub fn dot(a: D3, b: D3) f64 {
    return @reduce(.Add, a * b);
}

pub fn length(a: D3) f64 {
    return @sqrt(dot(a, a));
}

pub fn cross(a: D3, b: D3) D3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
