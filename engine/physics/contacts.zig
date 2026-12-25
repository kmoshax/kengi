//! Points that push two bodies apart and rub against each other.
const math = @import("math");
const Mover = @import("mover.zig").Mover;
const Pace = @import("pace.zig").Pace;
const Point = @import("touch.zig").Point;
const sideOf = @import("hull.zig").sideOf;
const V3 = math.V3;
const splat = math.splat;

/// Things may sink this far into each other, so that they stay in touch while they lie still.
const sinks_in = 0.001;

/// Things that are inside each other leave no faster than this.
const fastest_way_out = 2;

/// Slower than this nothing jumps back up.
const slowest_bounce = 1;

/// A point is the same as in the step before when it has moved less than this along the body.
const same_place = 0.03;

pub const Contact = struct {
    a: u16,
    b: u16,
    /// From `b` to `a`.
    normal: Row,
    sides: [2]Row,

    /// Where the point is on each body, as the body sees it.
    at_a: V3,
    at_b: V3,
    friction: f32,
    bounce: f32,
    came_at: f32,

    push: f32 = 0,
    rub: [2]f32 = .{ 0, 0 },
    strongest: f32 = 0,

    pub const Surface = struct { friction: f32, bounce: f32 };

    pub fn init(movers: []const Mover, a: u16, b: u16, normal: V3, point: Point, surface: Surface) Contact {
        const mover_a = &movers[a];
        const mover_b = &movers[b];
        const arm_a = point.on_a - mover_a.position;
        const arm_b = point.on_b - mover_b.position;
        const side = sideOf(normal);

        return .{
            .a = a,
            .b = b,
            .normal = .init(mover_a, mover_b, arm_a, arm_b, normal),
            .sides = .{
                .init(mover_a, mover_b, arm_a, arm_b, side),
                .init(mover_a, mover_b, arm_a, arm_b, math.cross(normal, side)),
            },
            .at_a = mover_a.turned.applyBack(arm_a),
            .at_b = mover_b.turned.applyBack(arm_b),
            .friction = surface.friction,
            .bounce = surface.bounce,
            .came_at = math.dot(mover_a.velocityAt(arm_a) - mover_b.velocityAt(arm_b), normal),
        };
    }

    pub fn start(self: *const Contact, movers: []Mover) void {
        const a = &movers[self.a];
        const b = &movers[self.b];
        self.normal.give(a, b, self.push);
        for (self.sides, self.rub) |side, rub| side.give(a, b, rub);
    }

    pub fn solve(self: *Contact, movers: []Mover, pace: *const Pace, round: Pace.Round) void {
        self.solveRubbing(movers);
        self.solvePush(movers, pace, round);
    }

    fn solveRubbing(self: *Contact, movers: []Mover) void {
        const a = &movers[self.a];
        const b = &movers[self.b];

        var rub: @Vector(2, f32) = undefined;
        rub[0] = self.rub[0] - self.sides[0].weight * self.sides[0].speed(a, b);
        rub[1] = self.rub[1] - self.sides[1].weight * self.sides[1].speed(a, b);

        const most = self.friction * self.push;
        const size = math.length(rub);
        if (size > most) rub *= @splat(most / size);

        const change = rub - @as(@Vector(2, f32), self.rub);
        self.rub = rub;
        self.sides[0].give(a, b, change[0]);
        self.sides[1].give(a, b, change[1]);
    }

    fn solvePush(self: *Contact, movers: []Mover, pace: *const Pace, round: Pace.Round) void {
        const a = &movers[self.a];
        const b = &movers[self.b];
        const speed = self.normal.speed(a, b);
        const apart = self.gap(a, b);

        const soft = if (b.inverse_mass == 0) pace.ground else pace.contact;
        const touches_later = apart > 0;
        const push = if (touches_later)
            self.push - self.normal.weight * (speed + apart / pace.seconds)
        else
            soft.correct(round, self.push, self.normal.weight, speed, @min(0, apart + sinks_in), fastest_way_out);

        const change = @max(0, push) - self.push;
        self.push += change;
        self.strongest = @max(self.strongest, self.push);
        self.normal.give(a, b, change);
    }

    pub fn jumpBack(self: *Contact, movers: []Mover) void {
        if (self.bounce == 0 or self.came_at > -slowest_bounce or self.strongest == 0) return;
        const a = &movers[self.a];
        const b = &movers[self.b];
        const change = @max(-self.push, -self.normal.weight * (self.normal.speed(a, b) + self.bounce * self.came_at));
        self.push += change;
        self.normal.give(a, b, change);
    }

    fn gap(self: *const Contact, a: *const Mover, b: *const Mover) f32 {
        const on_a = a.position + a.turned.apply(self.at_a);
        const on_b = b.position + b.turned.apply(self.at_b);
        return math.dot(on_a - on_b, self.normal.along);
    }
};

/// One direction in which two bodies push each other at a point, with everything that stays the same for a whole step.
const Row = struct {
    along: V3,
    /// Which way a push spins each body, and how fast when it is 1.
    around_a: V3,
    around_b: V3,
    spins_a: V3,
    spins_b: V3,
    /// The push that changes the speed by 1.
    weight: f32,

    fn init(a: *const Mover, b: *const Mover, arm_a: V3, arm_b: V3, along: V3) Row {
        const around_a = math.cross(arm_a, along);
        const around_b = math.cross(arm_b, along);
        const spins_a = a.inverse_inertia.apply(around_a);
        const spins_b = b.inverse_inertia.apply(around_b);
        const ease = a.inverse_mass + b.inverse_mass + math.dot(around_a, spins_a) + math.dot(around_b, spins_b);
        return .{
            .along = along,
            .around_a = around_a,
            .around_b = around_b,
            .spins_a = spins_a,
            .spins_b = spins_b,
            .weight = if (ease > 0) 1 / ease else 0,
        };
    }

    fn speed(self: *const Row, a: *const Mover, b: *const Mover) f32 {
        return math.dot(self.along, a.velocity - b.velocity) + math.dot(self.around_a, a.spin) - math.dot(self.around_b, b.spin);
    }

    fn give(self: *const Row, a: *Mover, b: *Mover, push: f32) void {
        a.velocity += self.along * splat(push * a.inverse_mass);
        a.spin += self.spins_a * splat(push);
        b.velocity -= self.along * splat(push * b.inverse_mass);
        b.spin -= self.spins_b * splat(push);
    }
};

/// What a contact leaves for the next step, so that a pile does not have to find its balance again.
pub const Memory = extern struct {
    a: u16,
    b: u16,
    at_a: [3]f32,
    push: f32,
    /// Along the surface, as the world sees it.
    rub: [3]f32,

    pub fn of(contact: *const Contact) Memory {
        return .{
            .a = contact.a,
            .b = contact.b,
            .at_a = contact.at_a,
            .push = contact.push,
            .rub = contact.sides[0].along * splat(contact.rub[0]) + contact.sides[1].along * splat(contact.rub[1]),
        };
    }

    pub fn isFor(self: *const Memory, contact: *const Contact) bool {
        return self.a == contact.a and self.b == contact.b and math.length(@as(V3, self.at_a) - contact.at_a) < same_place;
    }

    pub fn giveTo(self: *const Memory, contact: *Contact) void {
        contact.push = self.push;
        for (&contact.rub, contact.sides) |*rub, side| rub.* = math.dot(@as(V3, self.rub), side.along);
    }
};
