const math = @import("math");
const Matrix = @import("matrix.zig").Matrix;
const V3 = math.V3;
const splat = math.splat;

/// The outside of a body: a box, or a capsule that stands along its own y.
pub const Form = extern struct {
    /// From the middle to the sides, without what is round.
    half: [3]f32,
    /// How far the round outside is from that. A box has none.
    radius: f32,

    pub fn box(size: V3) Form {
        return .{ .half = size * splat(0.5), .radius = 0 };
    }

    /// `length` is from one end to the other, with both round ends.
    pub fn capsule(radius: f32, length: f32) Form {
        return .{ .half = .{ 0, @max(0, length * 0.5 - radius), 0 }, .radius = radius };
    }

    pub fn isRound(self: Form) bool {
        return self.radius > 0;
    }

    /// Half the size of the upright box around it.
    pub fn around(self: Form, turned: Matrix) V3 {
        const half: V3 = self.half;
        return @abs(turned.x) * splat(half[0]) + @abs(turned.y) * splat(half[1]) + @abs(turned.z) * splat(half[2]) + splat(self.radius);
    }

    /// From the middle to the nearest side.
    pub fn thinnest(self: Form) f32 {
        return if (self.isRound()) self.radius else @reduce(.Min, @as(V3, self.half));
    }

    /// From the middle to the point that is furthest away.
    pub fn furthest(self: Form) f32 {
        return math.length(@as(V3, self.half)) + self.radius;
    }

    /// How hard it is to spin around each of its own axes.
    pub fn inertia(self: Form, mass: f32) V3 {
        return if (self.isRound()) self.inertiaOfCapsule(mass) else self.inertiaOfBox(mass);
    }

    fn inertiaOfBox(self: Form, mass: f32) V3 {
        const square = @as(V3, self.half) * @as(V3, self.half);
        return V3{ square[1] + square[2], square[0] + square[2], square[0] + square[1] } * splat(mass / 3);
    }

    fn inertiaOfCapsule(self: Form, mass: f32) V3 {
        const radius = self.radius;
        const length = self.half[1] * 2;
        const share_of_ends = (4.0 / 3.0 * radius) / (length + 4.0 / 3.0 * radius);
        const ends = mass * share_of_ends;
        const tube = mass - ends;

        const along = tube * radius * radius * 0.5 + ends * radius * radius * 0.4;
        const across = tube * (length * length / 12 + radius * radius / 4) +
            ends * (radius * radius * 0.4 + length * length / 4 + length * radius * 0.375);
        return .{ across, along, across };
    }
};
