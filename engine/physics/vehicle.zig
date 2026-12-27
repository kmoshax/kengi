//! Something heavy that rides on springs and drives with its wheels.
//!
//! Each wheel looks for the ground below it once in a step. A step is cut into short parts, and in each part springs push, engine and
//! brakes turn the wheels, and tyres hold on. What a tyre gives follows from how much it slips, but it is never more than what would stop
//! the slipping. So a vehicle stands as still as a house, and no number is so stiff that it shakes. See docs/research/vehicles.md.
const std = @import("std");
const math = @import("math");
const physics = @import("physics.zig");
const Contact = @import("contacts.zig").Contact;
const Form = @import("form.zig").Form;
const Heavies = @import("heavy.zig").Heavies;
const Heavy = @import("heavy.zig").Heavy;
const Hull = @import("hull.zig").Hull;
const Make = @import("make.zig").Make;
const Matrix = @import("matrix.zig").Matrix;
const Mover = @import("mover.zig").Mover;
const Near = physics.Near;
const Pace = @import("pace.zig").Pace;
const Walls = @import("walls.zig").Walls;
const Bounds = @import("walls.zig").Bounds;
const fluid = @import("fluid.zig");
const touch = @import("touch.zig");
const V3 = math.V3;
const splat = math.splat;

const gravity = 9.81;

/// All that changes while it drives. Its position is the middle of its weight.
pub const State = extern struct {
    position: [3]f32,
    rotation: [4]f32,
    velocity: [3]f32,
    spin: [3]f32,
    /// How far the front wheels are turned to the right.
    steer: f32 = 0,
    /// From 1 on, and -1 is backward.
    gear: i32 = 1,
    /// Seconds until the next gear is in.
    shift: f32 = 0,
    wheels: [Make.most_wheels]Turning = @splat(.{}),

    pub const Turning = extern struct {
        /// How far it is above where it is on level ground.
        lift: f32 = 0,
        /// Radians each second, and all of them so far.
        speed: f32 = 0,
        angle: f32 = 0,
    };
};

/// What whoever drives wants.
pub const Wish = extern struct {
    /// From -1 to 1. Against the way it goes, that brakes.
    pedal: f32 = 0,
    /// To the right.
    steer: f32 = 0,
    holds: bool = false,
    /// Nobody sits at the wheel.
    is_left: bool = true,
    /// Its engine is dead.
    is_dead: bool = false,
};

/// What its body bumped into, all together: how much that changed its speed, and where it was hardest.
pub const Jolt = extern struct { speed: f32 = 0, at: [3]f32 = @splat(0) };

const most_contacts = 64;
/// Places in the list of movers.
const own = 0;
const ground = 1;
const first_other = 2;

/// Things this near are looked at.
const margin = 0.02;
const body_friction = 0.35;

/// So much a tyre slips when it holds best: of its speed ahead, and to the side.
const best_slip = 0.1;
const best_drift = 0.15;
/// Slower than the first nothing slips, and faster than the second all is as above.
const holds_still_below = 0.7;
const slips_above = 3;

/// Around the lower half of a wheel, so that it rolls over an edge and does not jump onto it.
const looks = [_]f32{ 0, -0.26, 0.26, -0.52, 0.52, -0.79, 0.79, -1.05, 1.05 };

/// What a step scribbles on. Nothing in it is needed afterwards.
pub const Paper = struct {
    movers: [first_other + Heavies.most]Mover,
    walls: Walls,
    hull: Hull,
    other_hull: Hull,
    contacts: [most_contacts]Contact,
    solids: [400]Solid,
    /// Those of others.
    boxes: [Heavies.most * Heavy.most_boxes]physics.TurnedBox,
};

/// Something that wheels may stand on. Without planes it is an upright box.
const Solid = struct { low: V3, high: V3, planes: []const physics.Plane, mover: u16 };

/// The ground below one wheel.
const Floor = struct {
    touches: bool = false,
    normal: V3 = .{ 0, 1, 0 },
    mover: u16 = ground,
    /// Where it touches, from the middle of the weight.
    arm: V3 = @splat(0),
    /// How hard it is pressed down in this part of the step.
    press: f32 = 0,
    ahead: V3 = @splat(0),
    aside: V3 = @splat(0),
    /// What the brake can still hold at the ground when the wheel no longer turns.
    held: f32 = 0,
    is_locked: bool = false,
};

/// Moves it on by `seconds`. `near` is everything that stands around it, and `others` is what can be pushed.
pub fn drive(paper: *Paper, near: *const Near, make: *const Make, state: *State, wish: Wish, others: []Heavy, seconds: f32) Jolt {
    var trip: Trip = .{ .paper = paper, .make = make, .state = state, .wish = wish, .pace = .of(seconds), .seconds = seconds };
    trip.begin(others);
    trip.steer();
    trip.chooseGear();
    trip.findFloors(near, others);
    trip.findContacts(near, others);

    for (0..trip.pace.parts) |part| {
        trip.fall();
        trip.ride();
        trip.turnWheels();
        trip.holdOn(part % 2 == 1);
        trip.keepUpright();
        trip.bump(others.len);
    }
    trip.end(others);
    return trip.jolt;
}

/// Everywhere it can be within the next step.
pub fn boundsOf(make: *const Make, position: V3, velocity: V3, seconds: f32) Bounds {
    const reach = splat(make.reach + margin + math.length(velocity) * seconds * 1.5);
    return .{ .low = position - reach, .high = position + reach };
}

/// Lets it float in what `World.fluid(place)` gives, for as long as it `keeps` the air inside, from 0 to 1. Gives how much of it is in there.
pub fn swim(make: *const Make, state: *State, comptime World: type, keeps: f32, seconds: f32) f32 {
    const Lifting = struct {
        share: f32,

        pub fn fluid(self: @This(), place: V3) ?physics.Fluid {
            var found: physics.Fluid = World.fluid(place) orelse return null;
            found.density *= self.share;
            return found;
        }
    };
    // Full of air it swims with a little more than half of it below the surface.
    const goes_in = 0.6;
    const usual = 1000;
    const half: V3 = make.boxes[0].half;
    const carries = @reduce(.Mul, half * splat(2)) * usual * goes_in;
    var mover = moverOf(make, state);
    const lifting: Lifting = .{ .share = make.mass / carries * (0.25 + 0.75 * keeps) };
    const inside = fluid.carry(&mover, .{ .half = half, .radius = 0 }, lifting, .{ 0, -gravity, 0 }, seconds);
    state.velocity = mover.velocity;
    state.spin = mover.spin;
    return inside;
}

fn moverOf(make: *const Make, state: *const State) Mover {
    const inverse_inertia = splat(1) / @as(V3, make.inertia);
    const turned: Matrix = .fromRotation(state.rotation);
    return .{
        .position = state.position,
        .rotation = state.rotation,
        .turned = turned,
        .velocity = state.velocity,
        .spin = state.spin,
        .inverse_mass = 1 / make.mass,
        .own_inverse_inertia = inverse_inertia,
        .inverse_inertia = turned.scaled(inverse_inertia),
    };
}

const Trip = struct {
    paper: *Paper,
    make: *const Make,
    state: *State,
    wish: Wish,
    pace: Pace,
    seconds: f32,
    floors: [Make.most_wheels]Floor = @splat(.{}),
    contact_count: usize = 0,
    jolt: Jolt = .{},
    jolts: V3 = @splat(0),
    hardest: f32 = 0,
    /// The pedal, once it is known which way it goes.
    drives: f32 = 0,
    brakes: f32 = 0,

    fn begin(self: *Trip, others: []const Heavy) void {
        const movers = &self.paper.movers;
        movers[own] = moverOf(self.make, self.state);
        movers[ground] = .{};
        for (others, movers[first_other..][0..others.len]) |*other, *mover| mover.* = other.mover();
        self.readPedal();
    }

    fn body(self: *const Trip) *Mover {
        return &self.paper.movers[own];
    }

    fn ahead(self: *const Trip) V3 {
        return -self.body().turned.z;
    }

    fn speedAhead(self: *const Trip) f32 {
        return math.dot(self.body().velocity, self.ahead());
    }

    fn wheels(self: *const Trip) []const Make.Wheel {
        return self.make.allWheels();
    }

    fn turnings(self: *const Trip) []State.Turning {
        return self.state.wheels[0..self.make.wheel_count];
    }

    fn allFloors(self: *Trip) []Floor {
        return self.floors[0..self.make.wheel_count];
    }

    fn readPedal(self: *Trip) void {
        const nearly_stands = 0.8;
        const pedal = self.wish.pedal;
        const speed = self.speedAhead();
        if (self.wish.is_left) {
            self.brakes = 0.5;
        } else if (pedal == 0) {
            self.brakes = if (@abs(speed) < nearly_stands) 0.6 else 0;
        } else if (speed * std.math.sign(pedal) < -nearly_stands) {
            self.brakes = @abs(pedal);
        } else if (!self.wish.is_dead) {
            self.drives = pedal;
        }
    }

    /// The faster it goes, the less the wheels turn: just so far that the tyres can still hold. When it slides, they turn toward where
    /// it goes.
    fn steer(self: *Trip) void {
        if (self.wish.is_left) return;
        const make = self.make;
        const speed = self.speedAhead();
        const holds = std.math.atan(make.base * make.grip * gravity * 1.1 / @max(speed * speed, 0.1)) + best_drift * 0.4;
        const widest = @min(make.turns, holds);

        // Whoever drives steers against a slide without thinking. What leans into turns would fall over by that.
        const slides = if (speed > 4 and !make.is_balanced) std.math.atan(math.dot(self.body().velocity, self.body().turned.x) / speed) else 0;
        const wanted = math.clamp(self.wish.steer * widest + slides * 0.6, -make.turns, make.turns);
        self.state.steer = math.approach(self.state.steer, wanted, 3.6 * self.seconds);
    }

    fn chooseGear(self: *Trip) void {
        const state = self.state;
        const make = self.make;
        state.shift = @max(0, state.shift - self.seconds);
        if (self.drives < 0) {
            state.gear = -1;
            return;
        }
        if (state.gear < 1) {
            if (self.drives > 0) state.gear = 1;
            return;
        }
        if (state.shift > 0) return;

        const speed = @abs(self.speedAhead());
        const gear: usize = @intCast(state.gear);
        if (gear < make.gear_count and speed > make.gears[gear - 1] * 0.97) {
            state.gear += 1;
            state.shift = 0.16;
        } else if (gear > 1 and speed < make.gears[gear - 2] * 0.7) {
            state.gear -= 1;
            state.shift = 0.1;
        }
    }

    /// Of the wheels that the engine turns, on average.
    fn rimSpeed(self: *const Trip) f32 {
        var sum: f32 = 0;
        for (self.wheels(), self.turnings()) |*wheel, turning| {
            if (wheel.drives) sum += turning.speed * wheel.radius;
        }
        return sum / self.make.driven;
    }

    fn findFloors(self: *Trip, near: *const Near, others: []const Heavy) void {
        const solids = self.gatherSolids(near, others);
        const mover = self.body();
        const falls = @max(0, -mover.velocity[1]) * self.seconds * 1.5 + margin;
        for (self.wheels(), self.allFloors(), self.turnings()) |*wheel, *floor, *turning| {
            const turn = self.state.steer * wheel.steers;
            const heading = self.ahead() * splat(@cos(turn)) + mover.turned.x * splat(@sin(turn));
            const lift = self.findFloor(solids, wheel, floor, heading, falls) orelse {
                turning.lift = math.approach(turning.lift, -wheel.down, 1.5 * self.seconds);
                continue;
            };
            turning.lift = lift;
            floor.ahead = math.normalize(heading - floor.normal * splat(math.dot(heading, floor.normal)));
            floor.aside = math.cross(floor.ahead, floor.normal);
        }
    }

    /// Gives how far the ground lifts the wheel, or nothing when there is none.
    fn findFloor(self: *Trip, solids: []const Solid, wheel: *const Make.Wheel, floor: *Floor, heading: V3, falls: f32) ?f32 {
        const mover = self.body();
        const above = mover.turned.y;
        const highest = mover.position + mover.turned.apply(@as(V3, wheel.at) + V3{ 0, wheel.up, 0 });
        var lift: ?f32 = null;
        for (looks) |angle| {
            const rim = wheel.radius * @cos(angle);
            const start = highest + heading * splat(wheel.radius * @sin(angle));
            const found = lookDown(solids, start, above, rim + wheel.up + wheel.down + falls) orelse continue;
            const lifted = wheel.up - (found.far - rim);
            if (lift != null and lifted <= lift.?) continue;
            lift = lifted;
            floor.touches = true;
            floor.normal = found.normal;
            floor.mover = found.mover;
        }
        return lift;
    }

    fn gatherSolids(self: *Trip, near: *const Near, others: []const Heavy) []const Solid {
        const reach = splat(self.make.reach);
        const around: Bounds = .{ .low = self.body().position - reach, .high = self.body().position + reach };
        var solids: std.ArrayList(Solid) = .initBuffer(&self.paper.solids);
        for (near.shapes[0..near.shape_count]) |shape| {
            addSolid(&solids, around, .{ .low = shape.low, .high = shape.high, .planes = shape.planes, .mover = ground });
        }
        for (near.boxes[0..near.box_count]) |box| {
            const half = @as(V3, box.size) * splat(0.5);
            addSolid(&solids, around, .{ .low = box.center - half, .high = box.center + half, .planes = &.{}, .mover = ground });
        }

        var boxes: std.ArrayList(physics.TurnedBox) = .initBuffer(&self.paper.boxes);
        for (others, first_other..) |*other, mover| for (other.allBoxes()) |piece| {
            const box = boxes.addOneAssumeCapacity();
            box.* = other.turnedBox(piece);
            addSolid(&solids, around, .{ .low = box.low, .high = box.high, .planes = &box.planes, .mover = @intCast(mover) });
        };
        return solids.items;
    }

    fn findContacts(self: *Trip, near: *const Near, others: []const Heavy) void {
        const paper = self.paper;
        const mover = self.body();
        const within = margin + math.length(mover.velocity) * self.seconds;
        paper.walls.take(near, boundsOf(self.make, mover.position, mover.velocity, self.seconds));

        for (self.make.allBoxes()) |piece| {
            const middle = mover.position + mover.turned.apply(piece.middle);
            const form: Form = .{ .half = piece.half, .radius = 0 };
            const around = form.around(mover.turned) + splat(within + math.length(mover.spin) * self.make.reach * self.seconds);
            const bounds: Bounds = .{ .low = middle - around, .high = middle + around };
            paper.hull.setBox(middle, mover.turned, piece.half);
            paper.walls.hideFaces(form, &.{ .position = middle, .turned = mover.turned });

            for (paper.walls.all(), paper.walls.bounds[0..paper.walls.count]) |*wall, wall_bounds| {
                if (bounds.overlap(wall_bounds)) self.touchOther(wall, ground, within);
            }
            for (others, first_other..) |*other, number| self.touchHeavy(other, @intCast(number), bounds, within);
        }
    }

    fn touchHeavy(self: *Trip, other: *const Heavy, number: u16, bounds: Bounds, within: f32) void {
        const mover = &self.paper.movers[number];
        const comes = math.length(mover.velocity) * self.seconds;
        for (other.allBoxes()) |piece| {
            const middle = mover.position + mover.turned.apply(piece.middle);
            const form: Form = .{ .half = piece.half, .radius = 0 };
            const around = form.around(mover.turned) + splat(comes);
            if (!bounds.overlap(.{ .low = middle - around, .high = middle + around })) continue;
            self.paper.other_hull.setBox(middle, mover.turned, piece.half);
            self.touchOther(&self.paper.other_hull, number, within + comes);
        }
    }

    fn touchOther(self: *Trip, other: *const Hull, mover: u16, within: f32) void {
        const found = touch.find(.{ .hull = &self.paper.hull, .radius = 0 }, .{ .hull = other, .radius = 0 }, within);
        for (found.all()) |point| {
            if (self.contact_count == most_contacts) return;
            const surface: Contact.Surface = .{ .friction = body_friction, .bounce = 0 };
            self.paper.contacts[self.contact_count] = .init(&self.paper.movers, own, mover, found.normal, point, surface);
            self.contact_count += 1;
        }
    }

    /// Its weight, the air, and what always rubs a little.
    fn fall(self: *Trip) void {
        const mover = self.body();
        const speed = math.length(mover.velocity);
        const brake = self.make.air * speed * speed + self.make.rubs * @min(1, speed);
        mover.velocity = math.approach(mover.velocity, @as(V3, @splat(0)), brake * self.pace.seconds);
        mover.velocity[1] -= gravity * self.pace.seconds;
        mover.spin *= splat(1 - 0.25 * self.pace.seconds);
    }

    /// Springs, dampers, and the bars that hold two wheels of an axle level.
    fn ride(self: *Trip) void {
        const mover = self.body();
        const part = self.pace.seconds;
        for (self.wheels(), self.allFloors(), self.turnings()) |*wheel, *floor, *turning| {
            floor.press = 0;
            if (!floor.touches) continue;

            floor.arm = mover.turned.apply(@as(V3, wheel.at) + V3{ 0, turning.lift, 0 }) - floor.normal * splat(wheel.radius);
            const comes = -math.dot(self.speedOn(floor), floor.normal);
            const rate = comes / @max(0.35, math.dot(floor.normal, mover.turned.y));
            turning.lift += rate * part;
            if (turning.lift < -wheel.down) continue;

            const beside = if (wheel.partner < 0) turning.lift else @max(self.state.wheels[@intCast(wheel.partner)].lift, -wheel.down);
            const force = wheel.load + wheel.stiffness * turning.lift + wheel.damping * rate + wheel.bar * (turning.lift - beside);
            floor.press = @max(0, force) * part;
            const over = turning.lift - wheel.up;
            if (over > 0) floor.press += @max(0, @min(over * 15, 1.5) + comes) / easeOf(mover, floor.arm, floor.normal) * 0.3;
            self.push(floor, floor.arm, floor.normal * splat(floor.press));
        }
    }

    /// How fast the vehicle moves over the ground there.
    fn speedOn(self: *const Trip, floor: *const Floor) V3 {
        const mover = self.body();
        const other = &self.paper.movers[floor.mover];
        return mover.velocityAt(floor.arm) - other.velocityAt(mover.position + floor.arm - other.position);
    }

    /// The ground pushes the vehicle, and the other way round.
    fn push(self: *Trip, floor: *const Floor, arm: V3, impulse: V3) void {
        const mover = self.body();
        mover.push(arm, impulse);
        if (floor.mover == ground) return;
        const other = &self.paper.movers[floor.mover];
        other.push(mover.position + floor.arm - other.position, -impulse);
    }

    /// The engine and the brakes.
    fn turnWheels(self: *Trip) void {
        const part = self.pace.seconds;
        const rim = self.rimSpeed();
        const force = self.engineForce(rim) / self.make.driven;
        for (self.wheels(), self.allFloors(), self.turnings()) |*wheel, *floor, *turning| {
            if (wheel.drives) {
                turning.speed += force * wheel.radius / wheel.inertia * part;
                // Driven wheels hold on to each other a little.
                turning.speed += (rim / wheel.radius - turning.speed) * 14 * part;
            }
            const whole = self.brakeOf(wheel, floor) * wheel.radius * part;
            const needed = wheel.inertia * @abs(turning.speed);
            floor.is_locked = whole > 0 and whole >= needed;
            floor.held = @max(0, whole - needed) / wheel.radius;
            turning.speed = if (floor.is_locked) 0 else turning.speed - std.math.sign(turning.speed) * whole / wheel.inertia;
        }
    }

    /// In newtons at the ground. The pedal brakes each wheel as much as it is pressed down, so that none of them slides before the others.
    fn brakeOf(self: *const Trip, wheel: *const Make.Wheel, floor: *const Floor) f32 {
        const make = self.make;
        var brake = self.brakes * make.brake / gravity * @max(floor.press / self.pace.seconds, wheel.load * 0.2);
        if (wheel.drives and self.drives == 0) brake += make.mass * 0.5 / make.driven;
        if (wheel.is_held and (self.wish.holds or self.wish.is_left)) brake += make.grip * wheel.load * 2.5;
        return brake;
    }

    /// In newtons at the ground, of all driven wheels together.
    fn engineForce(self: *const Trip, rim: f32) f32 {
        if (self.drives == 0 or self.state.shift > 0) return 0;
        const make = self.make;
        const top = if (self.state.gear < 0) make.backward else make.gears[@intCast(self.state.gear - 1)];
        const revs = rim * std.math.sign(self.drives) / top;
        return self.drives * make.power / top * torqueAt(revs) * self.careOf(rim);
    }

    /// Whoever drives with keys cannot press a pedal just a little. So the engine lets the wheels spin so much and no more.
    fn careOf(self: *const Trip, rim: f32) f32 {
        const spins_from = 0.12;
        const spins_to = 0.45;
        const goes = self.speedAhead();
        const slip = (rim - goes) * std.math.sign(self.drives) / @max(@abs(goes), 2.5);
        return math.clamp((spins_to - slip) / (spins_to - spins_from), 0, 1);
    }

    fn holdOn(self: *Trip, is_backward: bool) void {
        const count = self.make.wheel_count;
        for (0..count) |step| {
            const number = if (is_backward) count - 1 - step else step;
            const turning = &self.state.wheels[number];
            self.holdWheel(&self.make.wheels[number], &self.floors[number], turning);
            turning.angle += turning.speed * self.pace.seconds;
        }
    }

    /// A tyre pushes against wherever it slips to.
    fn holdWheel(self: *Trip, wheel: *const Make.Wheel, floor: *const Floor, turning: *State.Turning) void {
        if (floor.press == 0) return;
        const mover = self.body();
        // At the ground a push to the side leans a vehicle over, and at the height of its weight it does not.
        const height = mover.turned.y * splat(math.dot(floor.arm, mover.turned.y) * self.make.steady);
        const arm_aside = floor.arm - height;
        const arm_ahead = if (self.make.is_balanced) arm_aside else floor.arm;

        const speed = self.speedOn(floor);
        const goes = math.dot(speed, floor.ahead);
        const drifts = math.dot(speed, floor.aside);
        const slips = turning.speed * wheel.radius - goes;
        const whole = math.length(math.V2{ slips, drifts });
        if (whole < 1e-7) return;

        const most = floor.press * self.make.grip * wheel.grip * shareOf(goes, slips, drifts) / whole;
        const ease_ahead = easeOf(mover, arm_ahead, floor.ahead);
        const stops_ahead = if (floor.is_locked)
            @min(@abs(goes) / ease_ahead, floor.held)
        else
            @abs(slips) / (ease_ahead + wheel.radius * wheel.radius / wheel.inertia);
        const stops_aside = @abs(drifts) / easeOf(mover, arm_aside, floor.aside);

        const along = std.math.sign(slips) * @min(most * @abs(slips), stops_ahead);
        const across = -std.math.sign(drifts) * @min(most * @abs(drifts), stops_aside);
        self.push(floor, arm_ahead, floor.ahead * splat(along));
        self.push(floor, arm_aside, floor.aside * splat(across));
        if (!floor.is_locked) turning.speed -= along * wheel.radius / wheel.inertia;
    }

    /// What has its wheels in one line leans into each turn. Others can be turned a little in the air, and tipped over again when they lie
    /// on their side.
    fn keepUpright(self: *Trip) void {
        const mover = self.body();
        const way = self.ahead();
        const rolls = math.dot(mover.spin, way);
        const part = self.pace.seconds;
        if (self.make.is_balanced) {
            const lean = self.leanNow();
            const has_fallen = self.wish.is_left and @abs(lean) > 0.9;
            if (!has_fallen) mover.spin += way * splat(((self.leanWanted() - lean) * 500 - rolls * 40) * part);
            return;
        }
        if (self.wish.is_left) return;

        const is_lying = mover.turned.y[1] < 0.45 and math.length(mover.velocity) < 5;
        if (is_lying) {
            if (rolls * std.math.sign(self.wish.steer) < 2.2) mover.spin += way * splat(self.wish.steer * 34 * part);
        } else if (self.isInAir()) {
            mover.spin += (way * splat(self.wish.steer * 1.8) - mover.turned.x * splat(self.wish.pedal * 1.4)) * splat(part);
        }
    }

    /// To the right.
    fn leanNow(self: *const Trip) f32 {
        const way = self.ahead();
        const flat = math.length(math.V2{ way[0], way[2] });
        const above = self.body().turned.y;
        const aside: V3 = if (flat > 0.01) .{ -way[2] / flat, 0, way[0] / flat } else self.body().turned.x;
        return std.math.atan2(math.dot(above, aside), above[1]);
    }

    fn leanWanted(self: *const Trip) f32 {
        const on_its_stand = -0.18;
        if (self.wish.is_left) return on_its_stand;
        const speed = self.speedAhead();
        const pulls = speed * speed * @tan(self.state.steer) / self.make.base / gravity;
        return std.math.atan(math.clamp(pulls, -0.95, 0.95));
    }

    fn isInAir(self: *const Trip) bool {
        for (self.floors[0..self.make.wheel_count]) |floor| if (floor.press > 0) return false;
        return self.contact_count == 0;
    }

    /// The body itself against walls, the ground and others.
    fn bump(self: *Trip, other_count: usize) void {
        const movers = &self.paper.movers;
        const contacts = self.paper.contacts[0..self.contact_count];
        const before = movers[own].velocity;
        for (contacts) |*contact| contact.start(movers);
        for (contacts) |*contact| contact.solve(movers, &self.pace, .correct);

        movers[own].move(self.pace.seconds);
        for (movers[first_other..][0..other_count]) |*mover| mover.move(self.pace.seconds);
        for (contacts) |*contact| {
            contact.solve(movers, &self.pace, .settle);
            if (contact.push <= self.hardest) continue;
            self.hardest = contact.push;
            self.jolt.at = movers[own].position + movers[own].turned.apply(contact.at_a);
        }
        self.jolts += movers[own].velocity - before;
    }

    fn end(self: *Trip, others: []Heavy) void {
        const mover = self.body();
        self.jolt.speed = math.length(self.jolts);
        self.state.position = mover.position;
        self.state.rotation = mover.rotation;
        self.state.velocity = mover.velocity;
        self.state.spin = mover.spin;
        for (self.wheels(), self.turnings()) |*wheel, *turning| turning.lift = math.clamp(turning.lift, -wheel.down, wheel.up);
        for (others, self.paper.movers[first_other..][0..others.len]) |*other, moved| {
            if (other.mass == 0) continue;
            other.faster = moved.velocity - @as(V3, other.velocity);
            other.spun = moved.spin - @as(V3, other.spin);
        }
    }
};

fn addSolid(solids: *std.ArrayList(Solid), around: Bounds, solid: Solid) void {
    if (around.overlap(.{ .low = solid.low, .high = solid.high })) solids.appendBounded(solid) catch return;
}

const Below = struct { far: f32, normal: V3, mover: u16 };

fn lookDown(solids: []const Solid, from: V3, above: V3, reach: f32) ?Below {
    // What is steeper holds nobody up.
    const steepest = 0.35;
    var nearest: ?Below = null;
    var far = reach;
    for (solids) |*solid| {
        const end = from - above * splat(far);
        const way: Bounds = .{ .low = @min(from, end), .high = @max(from, end) };
        if (!way.overlap(.{ .low = solid.low, .high = solid.high })) continue;
        const found = entersAt(solid, from, -above, far) orelse continue;
        if (math.dot(found.normal, above) < steepest) continue;
        far = found.far;
        nearest = .{ .far = far, .normal = found.normal, .mover = solid.mover };
    }
    return nearest;
}

const Entered = struct { far: f32, normal: V3 };

/// Where a line comes into something from outside.
fn entersAt(solid: *const Solid, from: V3, direction: V3, reach: f32) ?Entered {
    if (solid.planes.len == 0) return entersBox(solid, from, direction, reach);
    var enters: f32 = 0;
    var leaves = reach;
    var normal: V3 = @splat(0);
    for (solid.planes) |plane| {
        const out: V3 = plane.normal;
        const outside = math.dot(out, from) - plane.far;
        const speed = math.dot(out, direction);
        const along_the_side = @abs(speed) < 1e-7;
        if (along_the_side) {
            if (outside > 0) return null;
        } else if (speed > 0) {
            leaves = @min(leaves, -outside / speed);
        } else if (-outside / speed > enters) {
            enters = -outside / speed;
            normal = out;
        }
    }
    return if (enters > 0 and enters <= leaves) .{ .far = enters, .normal = normal } else null;
}

fn entersBox(solid: *const Solid, from: V3, direction: V3, reach: f32) ?Entered {
    var enters: f32 = 0;
    var leaves = reach;
    var normal: V3 = @splat(0);
    inline for (0..3) |axis| {
        const along_the_side = @abs(direction[axis]) < 1e-7;
        if (along_the_side) {
            if (from[axis] < solid.low[axis] or from[axis] > solid.high[axis]) return null;
        } else {
            const to_low = (solid.low[axis] - from[axis]) / direction[axis];
            const to_high = (solid.high[axis] - from[axis]) / direction[axis];
            leaves = @min(leaves, @max(to_low, to_high));
            if (@min(to_low, to_high) > enters) {
                enters = @min(to_low, to_high);
                normal = @splat(0);
                normal[axis] = if (direction[axis] > 0) -1 else 1;
            }
        }
    }
    return if (enters > 0 and enters <= leaves) .{ .far = enters, .normal = normal } else null;
}

/// How much faster a push of 1 along this way makes the place there.
fn easeOf(mover: *const Mover, arm: V3, along: V3) f32 {
    const around = math.cross(arm, along);
    return mover.inverse_mass + math.dot(around, mover.inverse_inertia.apply(around));
}

/// How much of its best a tyre holds when it goes, slips and drifts so fast.
fn shareOf(goes: f32, slips: f32, drifts: f32) f32 {
    const speed = @max(@abs(goes), 1);
    const amount = math.length(math.V2{ slips / speed / best_slip, drifts / speed / best_drift });
    const quick = @max(@abs(goes), @abs(slips), @abs(drifts));
    const rolls = math.clamp((quick - holds_still_below) / (slips_above - holds_still_below), 0, 1);
    return 1 + (holdAt(amount) - 1) * rolls;
}

/// The same at so many times the slip at which it holds best. It is the curve of Pacejka, with two of its numbers.
fn holdAt(slip: f32) f32 {
    const shape = 1.42;
    const steep = 2.0;
    return @sin(shape * std.math.atan(steep * slip));
}

/// What an engine gives at so much of its highest revolutions. At those it gives 1.
fn torqueAt(revs: f32) f32 {
    const from_best = revs - 0.55;
    const left = math.clamp((1.05 - revs) / 0.05, 0, 1);
    return (1.2 - from_best * from_best) * left;
}
