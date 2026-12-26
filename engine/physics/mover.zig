const math = @import("math");
const Body = @import("body.zig").Body;
const Form = @import("form.zig").Form;
const Matrix = @import("matrix.zig").Matrix;
const V3 = math.V3;
const Q = math.rotation.Q;
const splat = math.splat;

/// Nothing turns faster, in radians each second.
const fastest_spin = 120;

fn possible(spin: V3) V3 {
    const speed = math.length(spin);
    return if (speed > fastest_spin) spin * splat(fastest_spin / speed) else spin;
}

/// A body while a step is worked out. What sleeps, and the world itself, has no mass here: nothing moves it.
pub const Mover = struct {
    position: V3 = @splat(0),
    rotation: Q = math.rotation.none,
    turned: Matrix = .fromRotation(math.rotation.none),
    velocity: V3 = @splat(0),
    spin: V3 = @splat(0),

    inverse_mass: f32 = 0,
    /// Around its own axes, and as the world sees it.
    own_inverse_inertia: V3 = @splat(0),
    inverse_inertia: Matrix = .zero,

    pub fn of(body: *const Body, is_awake: bool) Mover {
        var mover: Mover = .{ .position = body.position, .rotation = body.rotation, .turned = .fromRotation(body.rotation) };
        if (!is_awake) return mover;

        mover.velocity = body.velocity;
        mover.spin = possible(body.spin);
        mover.inverse_mass = 1 / body.mass;
        mover.own_inverse_inertia = splat(1) / body.form.inertia(body.mass);
        mover.inverse_inertia = mover.turned.scaled(mover.own_inverse_inertia);
        return mover;
    }

    pub fn velocityAt(self: *const Mover, arm: V3) V3 {
        return self.velocity + math.cross(self.spin, arm);
    }

    /// How fast the outermost point moves because of its spin.
    pub fn turningSpeed(self: *const Mover, form: Form) f32 {
        return math.length(self.spin) * form.furthest();
    }

    pub fn fastestPoint(self: *const Mover, form: Form) f32 {
        return math.length(self.velocity) + self.turningSpeed(form);
    }

    pub fn push(self: *Mover, arm: V3, impulse: V3) void {
        self.velocity += impulse * splat(self.inverse_mass);
        self.spin += self.inverse_inertia.apply(math.cross(arm, impulse));
    }

    pub fn twist(self: *Mover, impulse: V3) void {
        self.spin += self.inverse_inertia.apply(impulse);
    }

    pub fn move(self: *Mover, seconds: f32) void {
        self.spin = possible(self.spin);
        self.position += self.velocity * splat(seconds);
        const half = self.spin * splat(seconds * 0.5);
        const change = math.rotation.mul(.{ half[0], half[1], half[2], 0 }, self.rotation);
        self.rotation = math.normalize(self.rotation + change);
        self.turned = .fromRotation(self.rotation);
        self.inverse_inertia = self.turned.scaled(self.own_inverse_inertia);
    }
};
