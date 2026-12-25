const math = @import("math");
const V3 = math.V3;
const splat = math.splat;

/// Three columns: where x, y and z end up.
pub const Matrix = struct {
    x: V3,
    y: V3,
    z: V3,

    pub const zero: Matrix = .{ .x = @splat(0), .y = @splat(0), .z = @splat(0) };

    pub fn fromRotation(q: math.rotation.Q) Matrix {
        const x, const y, const z, const w = @as([4]f32, q);
        return .{
            .x = .{ 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y) },
            .y = .{ 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x) },
            .z = .{ 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y) },
        };
    }

    pub fn apply(self: Matrix, v: V3) V3 {
        return self.x * splat(v[0]) + self.y * splat(v[1]) + self.z * splat(v[2]);
    }

    /// The other way round, for a matrix that only turns.
    pub fn applyBack(self: Matrix, v: V3) V3 {
        return .{ math.dot(self.x, v), math.dot(self.y, v), math.dot(self.z, v) };
    }

    pub fn plus(self: Matrix, other: Matrix) Matrix {
        return .{ .x = self.x + other.x, .y = self.y + other.y, .z = self.z + other.z };
    }

    /// What `scales` does along the axes of a turned thing, seen from the world.
    pub fn scaled(turned: Matrix, scales: V3) Matrix {
        const x = turned.x * splat(scales[0]);
        const y = turned.y * splat(scales[1]);
        const z = turned.z * splat(scales[2]);
        return .{
            .x = x * splat(turned.x[0]) + y * splat(turned.y[0]) + z * splat(turned.z[0]),
            .y = x * splat(turned.x[1]) + y * splat(turned.y[1]) + z * splat(turned.z[1]),
            .z = x * splat(turned.x[2]) + y * splat(turned.y[2]) + z * splat(turned.z[2]),
        };
    }

    /// The matrix that undoes this one, if its rows are the same as its columns. Zero when nothing undoes it.
    pub fn inverse(self: Matrix) Matrix {
        const across = math.cross(self.y, self.z);
        const size = math.dot(self.x, across);
        if (@abs(size) < 1e-20) return .zero;

        const share = splat(1 / size);
        return .{
            .x = across * share,
            .y = math.cross(self.z, self.x) * share,
            .z = math.cross(self.x, self.y) * share,
        };
    }
};
