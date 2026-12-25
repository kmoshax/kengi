const math = @import("math");
const physics = @import("physics");
const rotation = math.rotation;
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Everything is sent to everybody, so it is rounded to so many parts of a metre, of a radian, and of one of them each second. That
/// is too little to be seen, and leaves short numbers.
const place_parts = 2048;
const angle_parts = 4096;
const speed_parts = 64;

/// All that a `Body` says.
pub const Told = struct {
    size: Place,
    mass: f64,
    bounce: f64,
    position: Place,
    /// Yaw, pitch and roll.
    facing: Place,
    velocity: Place,
    spin: Place,

    pub fn of(body: anytype) Told {
        return .{
            .size = body.size,
            .mass = body.mass,
            .bounce = body.bounce,
            .position = body.position,
            .facing = .{ body.facing.yaw, body.facing.pitch, body.facing.roll },
            .velocity = body.velocity,
            .spin = body.spin,
        };
    }

    pub fn toPhysics(self: Told) physics.Body {
        const facing: V3 = @floatCast(self.facing);
        return .{
            .form = .box(@floatCast(self.size)),
            .mass = @floatCast(self.mass),
            .bounce = @floatCast(self.bounce),
            .position = @as(V3, @floatCast(self.position)),
            .rotation = rotation.ofAngles(.{ .yaw = facing[0], .pitch = facing[1], .roll = facing[2] }),
            .velocity = @as(V3, @floatCast(self.velocity)),
            .spin = @as(V3, @floatCast(self.spin)),
        };
    }

    pub fn follow(self: *Told, body: *const physics.Body, is_asleep: bool) void {
        const lies_still = is_asleep and @reduce(.And, self.velocity == @as(Place, @splat(0))) and @reduce(.And, self.spin == @as(Place, @splat(0)));
        if (lies_still) return;

        const angles = rotation.toAngles(body.rotation);
        self.position = rounded(body.position, place_parts);
        self.facing = rounded(.{ angles.yaw, angles.pitch, angles.roll }, angle_parts);
        self.velocity = if (is_asleep) @splat(0) else rounded(body.velocity, speed_parts);
        self.spin = if (is_asleep) @splat(0) else rounded(body.spin, speed_parts);
    }

    pub fn writeTo(self: Told, body: anytype) void {
        body.position = self.position;
        body.facing = .{ .yaw = self.facing[0], .pitch = self.facing[1], .roll = self.facing[2] };
        body.velocity = self.velocity;
        body.spin = self.spin;
    }

    /// Without -0, which has other bytes than 0.
    fn rounded(value: V3, parts: f64) Place {
        return @round(@as(Place, value) * @as(Place, @splat(parts))) / @as(Place, @splat(parts)) + @as(Place, @splat(0));
    }
};
