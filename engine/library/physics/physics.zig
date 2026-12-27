//! Gives every entity that has a `Body` to the engine's physics, and writes down where it is afterwards. What the entity holds is
//! the truth: physics follows whatever the game changes there, and a program that takes over finds all of it again.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const Told = @import("told.zig").Told;
const things = @import("things.zig");
const Walkers = @import("walkers.zig").Walkers;
const rotation = math.rotation;
const V3 = math.V3;
const splat = math.splat;

/// Somebody who walks into something: in newtons, and in kilograms.
const strength = 500;
const weight = 80;

const room: usize = @max(1, things.most);
const Bodies = physics.Bodies(.{ .bodies = room, .joints = 1, .contacts = room * 16 });

/// One entity's place in physics.
const Member = struct {
    id: ?physics.BodyId = null,
    /// Another one for each that has the place.
    life: u16 = 0,
    /// What was written down the last time.
    told: Told = undefined,
};

var bodies: Bodies = .{};
var paper: Bodies.Paper = undefined;
var members: [things.most]Member = @splat(.{});
var walkers: Walkers = .{};

/// Whatever is fixed, as a part of the world that things bump into.
var fixed: [things.most]physics.TurnedBox = undefined;
var fixed_count: usize = 0;

pub const Mark = things.Mark;

pub fn marked() Mark {
    return .{};
}

/// How something spins after a push at a place, seen from its middle.
pub fn turnedBy(push: @Vector(3, f64), at: @Vector(3, f64), size: @Vector(3, f64), mass: f64, facing: anytype) @Vector(3, f64) {
    const turned = rotation.ofAngles(engine.anglesOf(facing));
    const turn = rotation.turn(rotation.back(turned), math.cross(@floatCast(at), @floatCast(push)));
    const inertia = physics.Form.box(@floatCast(size)).inertia(@floatCast(mass));
    return @as(V3, rotation.turn(turned, turn / inertia));
}

pub fn speedBelow(feet: @Vector(3, f64)) @Vector(3, f64) {
    return engine.speedBelow(@floatCast(feet));
}

/// Whatever the libraries of this game have put into the world to swim in.
const Fluids = struct {
    pub fn fluid(place: V3) ?physics.Fluid {
        return engine.fluidAt(place);
    }
};

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub const is_entities = true;

    pub fn now() things.Things {
        return .{ .world = engine.current.others };
    }

    /// Entities say where everything is, but not what sleeps, what lies on what, and where exactly.
    pub const Memory = struct { bodies: Bodies, members: [things.most]Member };

    pub fn begin(_: bool) void {
        bodies = .{};
        members = @splat(.{});
        walkers = .{};
    }

    pub fn remember() Memory {
        return .{ .bodies = bodies, .members = members };
    }

    pub fn recall(memory: Memory) void {
        bodies = memory.bodies;
        members = memory.members;
    }

    /// Gives how fast that moves which somebody pushes.
    pub fn walked(walk: engine.Walk) V3 {
        if (!engine.isGuess()) walkers.add(walk);
        const lost = walk.wanted - walk.got;
        const way: V3 = .{ lost[0], 0, lost[2] };
        const speed = math.length(way);
        if (speed < 0.01) return @splat(0);

        const direction = way / splat(speed);
        var touched: [4]things.Thing = undefined;
        const pushed = now().leanedOn(walk, direction, &touched);
        if (!engine.isGuess()) for (pushed) |*thing| push(walk, thing, direction, speed, @floatFromInt(pushed.len));

        var slowest = speed;
        for (pushed) |thing| slowest = @min(slowest, @max(0, math.dot(thing.velocity, direction)));
        return if (pushed.len == 0) @splat(0) else direction * splat(slowest);
    }

    /// What they saw may have moved on since then. So the push goes to the same place on it, wherever that is now.
    fn push(walk: engine.Walk, thing: *const things.Thing, direction: V3, speed: f32, count: f32) void {
        const member = &members[thing.index];
        const id = member.id orelse return;
        if (member.life != thing.life) return;

        const body = bodies.get(id);
        const wanted = speed * weight / (weight + body.mass) - math.dot(@as(V3, body.velocity), direction);
        if (wanted <= 0) return;

        // Nobody pushes above its middle, and a push beside it would only make it spin.
        const middle: V3 = .{ walk.to[0], @min(walk.to[1], thing.position[1]), walk.to[2] };
        const at = thing.nearestTo(middle) - thing.position;
        const most_push = strength * walk.seconds / count;
        bodies.hit(id, @as(V3, body.position) + at, direction, @min(wanted * body.mass, most_push));
    }

    pub fn carries(feet: V3) ?V3 {
        const thing = now().below(feet) orelse return null;
        return thing.velocityAt(feet);
    }

    pub fn heavies(low: V3, high: V3, found: *physics.Heavies) void {
        now().findHeavies(low, high, found);
    }

    pub fn jolted(heavy: physics.Heavy) void {
        const member = &members[heavy.index];
        const id = member.id orelse return;
        if (member.life == heavy.life) bodies.jolt(id, heavy.faster, heavy.spun);
    }

    pub fn changed(low: V3, high: V3) void {
        const margin = splat(0.05);
        bodies.wakeBetween(low - margin, high + margin);
    }

    pub fn step(seconds: f32) void {
        fixed_count = 0;
        things.each(engine.now.*, follow);
        for (walkers.all()) |box| {
            const half = @as(V3, box.size) * splat(0.5);
            bodies.wakeBetween(box.center - half, box.center + half);
        }
        bodies.swim(Fluids, seconds);
        const held: physics.TurnedBoxes = .{ .list = fixed[0..fixed_count] };
        bodies.step(&paper, engine.withoutEntities() ++ engine.movedByOthers(PartOfWorld) ++ .{ walkers, held }, seconds);
        walkers = .{};
        things.each(engine.now.*, tell);
    }

    /// The game may have made it, moved it, or taken it away.
    fn follow(index: usize, life: u16, body: anytype) void {
        const member = &members[index];
        if (member.id) |id| if (life != member.life or body.isFixed) {
            bodies.remove(id);
            member.* = .{};
        };
        if (life == 0) return;
        if (body.isFixed) {
            fixed[fixed_count] = .init(@floatCast(body.position), rotation.ofAngles(engine.anglesOf(body.facing)), @floatCast(body.size));
            fixed_count += 1;
            return;
        }

        const told: Told = .of(body);
        if (member.id) |id| {
            if (!std.meta.eql(told, member.told)) bodies.change(id).* = told.toPhysics();
        } else {
            member.* = .{ .id = bodies.add(told.toPhysics()), .life = life };
        }
        member.told = told;
    }

    fn tell(index: usize, life: u16, body: anytype) void {
        const member = &members[index];
        const id = member.id orelse return;
        if (life == 0) return;

        member.told.follow(bodies.get(id), bodies.isAsleep(id));
        member.told.writeTo(body);
    }

    pub fn show() void {
        const shared = engine.shared.*;
        shared.thing_count += @intCast(now().copyTo(shared.things[shared.thing_count..]));
    }
};
