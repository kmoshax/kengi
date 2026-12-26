const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const rotation = math.rotation;
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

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
        self.position = asSent(body.position);
        self.facing = asSent(.{ angles.yaw, angles.pitch, angles.roll });
        self.velocity = if (is_asleep) @splat(0) else asSent(body.velocity);
        self.spin = if (is_asleep) @splat(0) else asSent(body.spin);
    }

    pub fn writeTo(self: Told, body: anytype) void {
        body.position = self.position;
        body.facing = .{ .yaw = self.facing[0], .pitch = self.facing[1], .roll = self.facing[2] };
        body.velocity = self.velocity;
        body.spin = self.spin;
    }

    /// Exactly what the entity still holds in the next tick, so whatever differs then was changed by the game.
    fn asSent(value: V3) Place {
        return engine.asSent(@as(Place, value));
    }
};
