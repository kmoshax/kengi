//! What a game holds of a vehicle, and the same in the numbers of the engine's physics.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const parking = @import("parking.zig");
const rotation = math.rotation;
const State = physics.vehicle.State;
const V3 = math.V3;
const splat = math.splat;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

pub const Chassis = @import("root").types.driving.Chassis;
pub const Make = struct { number: u32 };

pub const most_makes = 64;
var makes: [most_makes]physics.Make = undefined;
/// The middle of the weight of each, from the middle of the ground below it.
var middles: [most_makes]Place = undefined;
var make_count: u32 = 0;

/// With a name, one stands wherever the map has a place that is called so.
pub fn make(plan: anytype, stands_at: anytype) Make {
    if (make_count == most_makes) @panic("a game has up to 64 kinds of vehicles");
    if (plan.blocks.items.len < 1 or plan.blocks.items.len > physics.Heavy.most_boxes) @panic("a vehicle has one to four blocks");
    if (plan.wheels.items.len < 1 or plan.wheels.items.len > physics.Make.most_wheels) @panic("a vehicle has one to six wheels");
    if (plan.gears < 1 or plan.gears > physics.Make.most_gears) @panic("a vehicle has one to six gears");

    var boxes: [physics.Heavy.most_boxes]physics.Heavy.Piece = undefined;
    for (plan.blocks.items, boxes[0..plan.blocks.items.len]) |block, *box| {
        box.* = .{ .middle = placeOf(block.at - plan.middle), .half = @as(V3, @floatCast(block.size)) * splat(0.5) };
    }
    var wheels: [physics.Make.most_wheels]physics.Make.Wheel = undefined;
    for (plan.wheels.items, wheels[0..plan.wheels.items.len]) |wheel, *own| own.* = .{
        .at = placeOf(wheel.at - plan.middle),
        .radius = @floatCast(wheel.radius),
        .steers = @floatCast(wheel.steers),
        .drives = wheel.drives,
        .is_held = wheel.isHeld,
        .grip = @floatCast(wheel.grip),
        .up = @floatCast(wheel.travel),
        .down = @floatCast(wheel.travel),
    };
    makes[make_count] = .of(.{
        .mass = @floatCast(plan.mass),
        .boxes = boxes[0..plan.blocks.items.len],
        .wheels = wheels[0..plan.wheels.items.len],
        .power = @floatCast(plan.power),
        .top = @floatCast(plan.top),
        .gears = @intCast(plan.gears),
        .brake = @floatCast(plan.brake),
        .grip = @floatCast(plan.grip),
        .turns = @floatCast(plan.turns),
        .swings = @floatCast(1 / plan.swing),
        .damps = @floatCast(plan.damps),
        .bars = @floatCast(plan.bars),
        .steady = @floatCast(plan.steady),
        .is_balanced = plan.isBalanced,
    });
    middles[make_count] = plan.middle;
    make_count += 1;
    const own: Make = .{ .number = make_count - 1 };
    if (stands_at.slice().len > 0) parking.standAt(stands_at.slice(), own);
    return own;
}

/// A plan says how far ahead something is, and physics how far behind.
pub fn placeOf(place: Place) [3]f32 {
    return .{ @floatCast(place[0]), @floatCast(place[1]), @floatCast(-place[2]) };
}

pub fn knownMake(own: Make) *const physics.Make {
    return &makes[own.number];
}

pub fn middleOf(own: Make) Place {
    return middles[own.number];
}

pub fn wheelsOf(own: Make) i64 {
    return knownMake(own).wheel_count;
}

pub fn radiusOf(own: Make, number: i64) f64 {
    return knownMake(own).wheels[@intCast(number)].radius;
}

pub fn stateOf(own: *const Chassis) State {
    var state: State = .{
        .position = @as(V3, @floatCast(own.position)),
        .rotation = rotation.ofAngles(engine.anglesOf(own.facing)),
        .velocity = @as(V3, @floatCast(own.velocity)),
        .spin = @as(V3, @floatCast(own.spin)),
        .steer = @floatCast(own.steer),
        .gear = @intCast(own.gear),
        .shift = @floatCast(own.shift),
    };
    for (&state.wheels, own.turnings) |*to, from| {
        to.* = .{ .lift = @floatCast(from.lift), .speed = @floatCast(from.speed), .angle = @floatCast(from.angle) };
    }
    return state;
}

pub fn store(own: *Chassis, state: *const State) void {
    const angles = rotation.toAngles(state.rotation);
    own.position = @as(V3, state.position);
    own.facing = .{ .yaw = angles.yaw, .pitch = angles.pitch, .roll = angles.roll };
    own.velocity = @as(V3, state.velocity);
    own.spin = @as(V3, state.spin);
    own.steer = state.steer;
    own.gear = state.gear;
    own.shift = state.shift;
    for (&own.turnings, state.wheels) |*to, from| {
        // Only how far it has turned since then is worth all digits, however long the way was.
        const before: f32 = @floatCast(to.angle);
        to.* = .{ .lift = from.lift, .speed = from.speed, .angle = to.angle + (from.angle - before) };
    }
}

/// `is_led` while somebody drives it.
pub fn heavyOf(own: *const Chassis, index: usize, life: u16, is_led: bool) physics.Heavy {
    var heavy = heavyAt(own.make, own.number, .{
        .position = @floatCast(own.position),
        .rotation = rotation.ofAngles(engine.anglesOf(own.facing)),
        .velocity = @floatCast(own.velocity),
        .spin = @floatCast(own.spin),
    }, index, life);
    heavy.is_led = is_led;
    return heavy;
}

const Moving = struct { position: V3, rotation: rotation.Q, velocity: V3, spin: V3 };

pub fn heavyAt(own: Make, number: i64, moving: Moving, index: usize, life: u16) physics.Heavy {
    const kind = knownMake(own);
    return .{
        .part = 0,
        .kind = own.number + 1,
        .index = @intCast(index),
        .life = life,
        .key = keyOf(number),
        .position = moving.position,
        .rotation = moving.rotation,
        .velocity = moving.velocity,
        .spin = moving.spin,
        .mass = kind.mass,
        .inertia = kind.inertia,
        .boxes = kind.boxes,
        .box_count = kind.box_count,
    };
}

/// Nothing for what is no vehicle.
pub fn makeOf(heavy: *const physics.Heavy) ?*const physics.Make {
    return if (heavy.kind == 0) null else &makes[heavy.kind - 1];
}

/// No entity has one of these, and there is one for each of its boxes.
pub fn keyOf(number: i64) u32 {
    return no_entity | @as(u32, @intCast(number)) * physics.Heavy.most_boxes;
}

pub fn numberOf(heavy: *const physics.Heavy) i64 {
    return (heavy.key & ~no_entity) / physics.Heavy.most_boxes;
}

const no_entity: u32 = 1 << 31;

pub fn velocityAt(own: *const Chassis, place: V3) V3 {
    return @as(V3, @floatCast(own.velocity)) + math.cross(@floatCast(own.spin), place - @as(V3, @floatCast(own.position)));
}

pub fn wheelNow(own: Chassis, number: i64) struct { Place, f64, f64, f64, f64, bool } {
    const kind = knownMake(own.make);
    const wheel = &kind.wheels[@intCast(number)];
    const turning = own.turnings[@intCast(number)];
    const body = rotation.ofAngles(engine.anglesOf(own.facing));
    const steer: f32 = @floatCast(own.steer * wheel.steers);
    const lift: f32 = @floatCast(turning.lift);
    const place = @as(V3, @floatCast(own.position)) + rotation.turn(body, @as(V3, wheel.at) + V3{ 0, lift, 0 });
    const steered = rotation.mul(body, rotation.ry(-steer));
    const angles = rotation.toAngles(rotation.mul(steered, rotation.rx(@floatCast(-@mod(turning.angle, 2 * std.math.pi)))));

    const touches = lift > -wheel.down + 0.002;
    const speed = velocityAt(&own, place - rotation.turn(body, .{ 0, wheel.radius, 0 }));
    const ahead = math.dot(speed, rotation.turn(steered, .{ 0, 0, -1 }));
    const aside = math.dot(speed, rotation.turn(steered, .{ 1, 0, 0 }));
    const slips = @as(f32, @floatCast(turning.speed)) * wheel.radius - ahead;
    return .{ @as(V3, place), angles.yaw, angles.pitch, angles.roll, if (touches) math.length(math.V2{ slips, aside }) else 0, touches };
}

pub fn turnedOn(own: Chassis, leans: f64, by: f64) struct { f64, f64, f64 } {
    const axis = rotation.mul(rotation.ofAngles(engine.anglesOf(own.facing)), rotation.rx(@floatCast(leans)));
    const angles = rotation.toAngles(rotation.mul(axis, rotation.ry(@floatCast(-by))));
    return .{ angles.yaw, angles.pitch, angles.roll };
}

/// An engine never stops turning, and turns faster while the next gear comes in.
pub fn revsOf(own: Chassis) f64 {
    const idles = 0.16;
    const kind = knownMake(own.make);
    var rim: f64 = 0;
    for (kind.allWheels(), own.turnings[0..kind.wheel_count]) |*wheel, turning| {
        if (wheel.drives) rim += @abs(turning.speed) * wheel.radius / kind.driven;
    }
    const top = if (own.gear < 0) kind.backward else kind.gears[@intCast(own.gear - 1)];
    return std.math.clamp(@max(rim / top, idles + own.works * 0.22), 0, 1);
}
