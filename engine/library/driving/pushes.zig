//! Whoever drives sees everybody else a moment ago, so what they bump into still stands there for a while and would be hit again in each
//! tick. Instead it goes on for them at once from where they hit it, until everybody has seen it move.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const chassis = @import("chassis.zig");
const Chassis = chassis.Chassis;
const step = @import("step.zig").step;
const rotation = math.rotation;
const vehicle = physics.vehicle;
const V3 = math.V3;
const splat = math.splat;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

pub const Pushed = @typeInfo(@FieldType(Chassis, "pushes")).array.child;

const nothing: Pushed = .{
    .who = 0,
    .number = 0,
    .felt = 0,
    .isNothing = false,
    .position = @splat(0),
    .facing = .{ .yaw = 0, .pitch = 0, .roll = 0 },
    .velocity = @splat(0),
    .spin = @splat(0),
};

/// So long after it was touched last, in seconds. On most connections it is seen where it went by then.
const lasts = 0.6;
/// Whoever is still inside of it then waits so long at most until they have left it.
const lasts_at_most = 1.5;
/// So much of that time it is shown where it is expected, and from then on nearer and nearer to where it is seen.
const certain = 0.2;
/// What gets less speed from a bump, in metres a second, has not been moved by it.
const felt = 0.05;
/// What has less than this part of the mass flies away and is not felt twice.
const light = 0.12;
/// As far around itself it looks for what it has pushed, in metres.
pub const searched = 5;

/// As others see them, in the same order as those that `expect` has changed.
var seen: [physics.Heavies.most]physics.Heavy = undefined;

pub fn hasAny(own: *const Chassis) bool {
    for (own.pushes) |push| if (push.who != 0) return true;
    return false;
}

fn pushOf(own: *Chassis, key: u32) ?*Pushed {
    for (&own.pushes) |*push| if (push.who == whoIs(key)) return push;
    return null;
}

fn whoIs(key: u32) i64 {
    return @as(i64, key) + 1;
}

/// In the place of whatever was touched the longest ago.
fn newPush(own: *Chassis, key: u32) *Pushed {
    var oldest = &own.pushes[0];
    for (&own.pushes) |*push| {
        if (push.who == 0) {
            oldest = push;
            break;
        }
        if (push.felt < oldest.felt) oldest = push;
    }
    oldest.* = nothing;
    oldest.who = whoIs(key);
    return oldest;
}

/// Puts what was pushed where it is by now, and leaves out what is not felt again.
pub fn expect(own: *Chassis, heavies: *physics.Heavies) void {
    var kept: usize = 0;
    for (heavies.all()) |heavy| {
        const place = &heavies.list[kept];
        seen[kept] = heavy;
        place.* = heavy;
        if (pushOf(own, heavy.key)) |push| {
            if (push.isNothing) continue;
            place.position = @as(V3, @floatCast(push.position));
            place.rotation = rotation.ofAngles(engine.anglesOf(push.facing));
            place.velocity = @as(V3, @floatCast(push.velocity));
            place.spin = @as(V3, @floatCast(push.spin));
        }
        kept += 1;
    }
    heavies.count = kept;
}

/// After it has bumped into them. Whoever sees everybody as they are now has nothing to expect.
pub fn remember(own: *Chassis, mass: f32, heavies: *physics.Heavies, seconds: f32) void {
    if (engine.current.others == engine.current.own) return;
    for (heavies.all(), seen[0..heavies.count]) |*heavy, *as_seen| {
        const is_felt = math.length(@as(V3, heavy.faster)) > felt;
        const push = pushOf(own, heavy.key) orelse if (is_felt) newPush(own, heavy.key) else continue;
        if (is_felt) push.felt = engine.clock();
        push.number = if (heavy.kind == 0) 0 else chassis.numberOf(heavy);
        push.isNothing = heavy.mass < mass * light;
        heavy.velocity = @as(V3, heavy.velocity) + @as(V3, heavy.faster);
        heavy.spin = @as(V3, heavy.spin) + @as(V3, heavy.spun);
        goOn(push, heavy, seconds);

        const age = engine.clock() - push.felt;
        if (age > lasts_at_most or age > lasts and !chassis.heavyOf(own, 0, 0, true).overlaps(as_seen)) push.* = nothing;
    }
    for (&own.pushes) |*push| if (push.who != 0 and engine.clock() - push.felt > lasts_at_most) {
        push.* = nothing;
    };
}

/// For as long as others need to see that it is gone, whoever drives goes through it.
pub fn forget(own: *Chassis, key: u32) void {
    const push = pushOf(own, key) orelse newPush(own, key);
    push.felt = engine.clock();
    push.isNothing = true;
}

/// Where whoever drives sees it: at first where it is expected, and then nearer and nearer to where everybody sees it.
pub fn shown(own: *const Chassis, other: Chassis) Chassis {
    const push = for (&own.pushes) |*push| {
        if (push.number == other.number and !push.isNothing) break push;
    } else return other;
    const age = engine.clock() - push.felt;
    const part = 1 - std.math.clamp((age - certain) / (lasts - certain), 0, 1);
    var place = other;
    place.position += (push.position - other.position) * @as(Place, @splat(part));
    const turned = rotation.mix(rotation.ofAngles(engine.anglesOf(other.facing)), rotation.ofAngles(engine.anglesOf(push.facing)), @floatCast(part));
    const angles = rotation.toAngles(turned);
    place.facing = .{ .yaw = angles.yaw, .pitch = angles.pitch, .roll = angles.roll };
    return place;
}

/// One tick of what was pushed: a vehicle rolls or slides, and everything else goes on as it is.
fn goOn(push: *Pushed, heavy: *const physics.Heavy, seconds: f32) void {
    var state: vehicle.State = .{ .position = heavy.position, .rotation = heavy.rotation, .velocity = heavy.velocity, .spin = heavy.spin };
    if (chassis.makeOf(heavy)) |make| {
        const ahead = math.dot(@as(V3, state.velocity), rotation.turn(state.rotation, .{ 0, 0, -1 }));
        for (make.allWheels(), state.wheels[0..make.wheel_count]) |*wheel, *turning| turning.speed = if (wheel.is_held) 0 else ahead / wheel.radius;
        _ = step(make, &state, .{ .holds = !heavy.is_led, .is_left = true }, &.{}, seconds);
    } else {
        state.position = @as(V3, state.position) + @as(V3, state.velocity) * splat(seconds);
    }
    const angles = rotation.toAngles(state.rotation);
    push.position = @as(V3, state.position);
    push.facing = .{ .yaw = angles.yaw, .pitch = angles.pitch, .roll = angles.roll };
    push.velocity = @as(V3, state.velocity);
    push.spin = @as(V3, state.spin);
}
