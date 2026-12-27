//! Lets vehicles drive. How they do it is known by the engine's physics. This tells it what stands around them, and what they are.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const chassis = @import("chassis.zig");
const Chassis = chassis.Chassis;
const parking = @import("parking.zig");
const Vehicles = @import("vehicles.zig").Vehicles;
const rotation = math.rotation;
const vehicle = physics.vehicle;
const V3 = math.V3;
const splat = math.splat;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// In quick.zig, beside the libraries.
extern fn kengi_drive(
    near: *const physics.Near,
    make: *const physics.Make,
    state: *vehicle.State,
    wish: *const vehicle.Wish,
    others: [*]physics.Heavy,
    other_count: usize,
    seconds: f32,
    jolt: *vehicle.Jolt,
) void;

/// Whoever is bumped into is seen a moment ago, and has not moved yet there. So long it is expected where the bump sends it.
const unseen_for = 0.3;
/// Who has hardly felt anything still stands in the way.
const felt = 0.3;
/// What has less than this part of the mass flies away and is not felt twice.
const light = 0.12;

/// Slower than this for so many seconds is standing still.
const nearly_still = 0.03;
const falls_asleep_after = 0.5;
/// So often whoever stands still looks whether the ground is still there, in ticks.
const looks_every = 30;

/// Seconds in water until it is full of it.
const fills_in = 7;
const dies_at = 0.5;

pub const Make = chassis.Make;
pub const make = chassis.make;
pub const middleOf = chassis.middleOf;
pub const wheelsOf = chassis.wheelsOf;
pub const radiusOf = chassis.radiusOf;
pub const wheelNow = chassis.wheelNow;
pub const turnedOn = chassis.turnedOn;
pub const revsOf = chassis.revsOf;

pub const parkedNear = parking.parkedNear;
pub const parkedOnWay = parking.parkedOnWay;
pub const parkedNumbered = parking.parkedNumbered;
pub const placesToPark = parking.placesToPark;
pub const firstNumbered = parking.firstNumbered;
pub const without = parking.without;

var near: physics.Near = .{};
var heavies: physics.Heavies = .{};

const Fluids = struct {
    pub fn fluid(place: V3) ?physics.Fluid {
        return engine.fluidAt(place);
    }
};

pub fn driven(before: Chassis, wish: anytype, dt: f64) struct { Chassis, f64, Place } {
    var next = before;
    const own = chassis.knownMake(before.make);
    const seconds: f32 = @floatCast(dt);
    const wanted: vehicle.Wish = .{
        .pedal = @floatCast(wish.pedal),
        .steer = @floatCast(wish.steer),
        .holds = wish.handbrake,
        .is_left = wish.isLeft,
        .is_dead = wish.isDead or before.soaked >= dies_at,
    };
    if (sleeps(&before)) return .{ before, 0, before.position };

    var state = chassis.stateOf(&before);
    const wet = vehicle.swim(own, &state, Fluids, @floatCast(1 - before.soaked), seconds);
    next.soaked = soakedAfter(before.soaked, wet, dt);
    findOthers(&next, own, &state, seconds);

    var jolt: vehicle.Jolt = .{};
    kengi_drive(&near, own, &state, &wanted, &heavies.list, heavies.count, seconds, &jolt);
    engine.jolt(heavies.all());

    next.works = if (wanted.is_left or wanted.is_dead) 0 else @abs(wish.pedal);
    remember(&next, own.mass, dt);
    chassis.store(&next, &state);
    const is_wanted = wish.pedal != 0 and !wanted.is_dead;
    rest(&next, &before, !is_wanted and wet == 0, dt);
    return .{ next, jolt.speed, @as(V3, jolt.at) };
}

/// What stands around it, and what it may push.
fn findOthers(own: *Chassis, kind: *const physics.Make, state: *const vehicle.State, seconds: f32) void {
    const bounds = vehicle.boundsOf(kind, state.position, state.velocity, seconds);
    near.find(engine.withoutEntities(), bounds.low, bounds.high);

    Vehicles.asking = own.number;
    defer Vehicles.asking = null;
    heavies.count = 0;
    engine.heaviesBetween(bounds.low, bounds.high, &heavies);

    var kept: usize = 0;
    for (heavies.all()) |heavy| {
        const place = &heavies.list[kept];
        place.* = heavy;
        if (bumpedInto(own, heavy.key)) |bumped| {
            if (bumped.isNothing) continue;
            place.position = @as(V3, heavy.position) + @as(V3, @floatCast(bumped.moved));
            place.velocity = @as(V3, heavy.velocity) + @as(V3, @floatCast(bumped.speed));
        }
        kept += 1;
    }
    heavies.count = kept;
}

const Bumped = @typeInfo(@FieldType(Chassis, "bumped")).array.child;

fn bumpedInto(own: *Chassis, key: u32) ?*Bumped {
    for (&own.bumped) |*bumped| if (bumped.who == @as(i64, key) + 1 and bumped.until > engine.clock()) return bumped;
    return null;
}

/// In the place of whatever was bumped into the longest ago.
fn newBumped(own: *Chassis, key: u32) *Bumped {
    var oldest = &own.bumped[0];
    for (&own.bumped) |*bumped| {
        if (bumped.until < oldest.until) oldest = bumped;
    }
    oldest.* = .{ .who = @as(i64, key) + 1, .until = 0, .isNothing = false, .speed = @splat(0), .moved = @splat(0) };
    return oldest;
}

fn remember(own: *Chassis, mass: f32, dt: f64) void {
    for (heavies.all()) |heavy| {
        const has_felt = math.length(@as(V3, heavy.faster)) > felt;
        const known = bumpedInto(own, heavy.key);
        const bumped = known orelse if (has_felt) newBumped(own, heavy.key) else continue;
        if (has_felt) bumped.until = engine.clock() + unseen_for;
        bumped.isNothing = heavy.mass < mass * light;
        bumped.speed += @as(V3, heavy.faster);
        bumped.moved += bumped.speed * @as(Place, @splat(dt));
    }
}

pub fn passing(before: Chassis, entity: anytype) Chassis {
    var next = before;
    const key = @as(u32, entity.at.thing) << 16 | entity.at.slot;
    const bumped = bumpedInto(&next, key) orelse newBumped(&next, key);
    bumped.until = engine.clock() + unseen_for;
    bumped.isNothing = true;
    return next;
}

/// What stands still costs nothing, and only looks now and then whether something was taken from below it.
fn sleeps(own: *const Chassis) bool {
    if (own.rests < falls_asleep_after or @reduce(.Or, own.velocity != @as(Place, @splat(0)))) return false;
    const tick = @as(i64, engine.shared.*.tick) + own.number;
    return @mod(tick, looks_every) != 0 and engine.fluidAt(@floatCast(own.position)) == null;
}

fn rest(next: *Chassis, before: *const Chassis, may_rest: bool, dt: f64) void {
    const is_slow = math.length(@as(V3, @floatCast(next.velocity))) < nearly_still and math.length(@as(V3, @floatCast(next.spin))) < nearly_still;
    if (!is_slow or !may_rest) {
        next.rests = 0;
        return;
    }
    next.rests = @min(before.rests + dt, falls_asleep_after);
    if (next.rests < falls_asleep_after) return;
    // It stays where it was, to the last digit.
    next.position = before.position;
    next.facing = before.facing;
    next.turnings = before.turnings;
    next.velocity = @splat(0);
    next.spin = @splat(0);
}

fn soakedAfter(before: f64, wet: f32, dt: f64) f64 {
    if (wet > 0.3) return @min(1, before + dt / fills_in);
    return if (before >= dies_at) before else @max(0, before - dt / fills_in / 4);
}

pub fn pushed(own: Chassis, by: Place, at: Place) struct { Place, Place } {
    const kind = chassis.knownMake(own.make);
    const turned = rotation.ofAngles(engine.anglesOf(own.facing));
    const turn = rotation.turn(rotation.back(turned), math.cross(@floatCast(at - own.position), @floatCast(by)));
    const spun = rotation.turn(turned, turn / @as(V3, kind.inertia));
    return .{ by / @as(Place, @splat(kind.mass)), @as(V3, spun) };
}

pub fn speedAt(own: Chassis, body: anytype, within: f64) ?Place {
    const place: V3 = @floatCast(body.center);
    const reach = @as(V3, @floatCast(body.size)) * splat(0.5) + splat(@floatCast(within));
    const heavy = chassis.heavyOf(&own, 0, 0);
    var found: physics.Near = .{};
    var boxes: [physics.Heavy.most_boxes]physics.TurnedBox = undefined;
    for (heavy.allBoxes(), boxes[0..heavy.box_count]) |piece, *box| box.* = heavy.turnedBox(piece);
    const all: physics.TurnedBoxes = .{ .list = boxes[0..heavy.box_count] };
    all.near(place - reach, place + reach, &found);
    if (!found.touches(place, reach * splat(2))) return null;
    return chassis.velocityAt(&own, place);
}

pub fn madeWay(at: Place, size: Place) Place {
    return Vehicles.now().madeWay(@floatCast(at), @floatCast(size)) orelse at;
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub const is_entities = true;

    pub fn now() Vehicles {
        return .now();
    }

    pub fn begin(_: bool) void {
        parking.begin();
    }

    pub fn carries(feet: V3) ?V3 {
        return now().speedBelow(feet);
    }

    pub fn heavies(low: V3, high: V3, found: *physics.Heavies) void {
        now().findHeavies(low, high, found);
    }

    pub fn jolted(heavy: physics.Heavy) void {
        Vehicles.jolt(heavy);
    }

    pub fn show() void {
        const shared = engine.shared.*;
        shared.thing_count += @intCast(now().copyTo(shared.things[shared.thing_count..]));
    }
};
