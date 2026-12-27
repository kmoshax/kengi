//! Finds the entities that have a `Body`.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const TurnedBox = physics.TurnedBox;
const rotation = math.rotation;
const V3 = math.V3;
const splat = math.splat;

pub const Mark = struct {};

/// Whoever is this near to something leans on it.
const lean = 0.04;

/// Whoever is this near to it, however high above or below, may push it.
const visit = 0.5;

/// One name of an entity, and the field in it that is a `Body`.
const Sort = struct { Known: type, field: []const u8, first: usize };

const sorts: []const Sort = found: {
    var found: []const Sort = &.{};
    var first = 0;
    for (engine.entities) |Known| {
        const info = @typeInfo(Known.Data).@"struct";
        for (info.field_names, info.field_types) |name, Field| {
            if (!isBody(Field)) continue;
            found = found ++ .{Sort{ .Known = Known, .field = name, .first = first }};
            first += Known.max;
        }
    }
    break :found found;
};

pub const most: usize = total: {
    var sum = 0;
    for (sorts) |sort| sum += sort.Known.max;
    break :total sum;
};

fn hasBody(comptime Known: type) bool {
    return for (sorts) |sort| {
        if (sort.Known == Known) break true;
    } else false;
}

fn isBody(comptime Field: type) bool {
    return @typeInfo(Field) == .@"struct" and @hasField(Field, "mark") and @FieldType(Field, "mark") == Mark;
}

/// Calls `do(index, life, body)` for every place where one can be. The life is 0 where there is none now.
pub fn each(world: *engine.World, comptime do: anytype) void {
    inline for (sorts) |sort| {
        for (&world.pool(sort.Known).places, sort.first..) |*place, index| {
            do(index, if (place.isThere()) place.life else 0, &@field(place.data, sort.field));
        }
    }
}

/// One of them, as it was at some moment.
pub const Thing = struct {
    index: usize,
    life: u16,
    /// The same number that tells it apart in a picture.
    key: u32,
    position: V3,
    facing: rotation.Angles,
    size: V3,
    velocity: V3,
    spin: V3,
    mass: f32,
    is_fixed: bool,

    /// How fast a place on it goes.
    pub fn velocityAt(self: *const Thing, place: V3) V3 {
        return self.velocity + math.cross(self.spin, place - self.position);
    }

    /// The place on it that is nearest to another.
    pub fn nearestTo(self: *const Thing, place: V3) V3 {
        const turned = rotation.ofAngles(self.facing);
        const half = self.size * splat(0.5);
        const inside = rotation.turn(rotation.back(turned), place - self.position);
        return self.position + rotation.turn(turned, @min(@max(inside, -half), half));
    }

    fn heavy(self: *const Thing) physics.Heavy {
        var boxes: [physics.Heavy.most_boxes]physics.Heavy.Piece = undefined;
        boxes[0] = .{ .middle = @splat(0), .half = self.size * splat(0.5) };
        return .{
            .part = 0,
            .index = @intCast(self.index),
            .life = self.life,
            .key = self.key,
            .position = self.position,
            .rotation = rotation.ofAngles(self.facing),
            .velocity = self.velocity,
            .spin = self.spin,
            .mass = if (self.is_fixed) 0 else self.mass,
            .inertia = physics.Form.box(self.size).inertia(self.mass),
            .boxes = boxes,
            .box_count = 1,
        };
    }

    fn box(self: *const Thing) TurnedBox {
        var made: TurnedBox = .init(self.position, rotation.ofAngles(self.facing), self.size);
        made.key = self.key;
        made.is_fixed = self.is_fixed;
        return made;
    }
};

/// Whether something of that size, however it is turned, may reach into there.
fn mayTouch(position: V3, size: V3, low: V3, high: V3) bool {
    const nearest = @min(@max(position, low), high);
    return math.length(position - nearest) <= math.length(size) * 0.5;
}

/// All of them, as a part of the world.
pub const Things = struct {
    world: *engine.World,

    /// What was found last. It stays until somebody asks again.
    var boxes: [most]TurnedBox = undefined;

    const everywhere: V3 = @splat(std.math.inf(f32));

    /// Those that may reach into there.
    fn between(self: Things, low: V3, high: V3, room: *[most]Thing) []const Thing {
        var count: usize = 0;
        inline for (sorts) |sort| {
            for (&self.world.pool(sort.Known).places, 0..) |*place, slot| {
                const is_itself = std.meta.eql(engine.current.who, self.world.pool(sort.Known).at(slot));
                if (!place.isThere() or is_itself) continue;
                const body = &@field(place.data, sort.field);
                if (!mayTouch(@floatCast(body.position), @floatCast(body.size), low, high)) continue;
                room[count] = .{
                    .index = sort.first + slot,
                    .life = place.life,
                    .key = @as(u32, sort.Known.index()) << 16 | @as(u32, @intCast(slot)),
                    .position = @floatCast(body.position),
                    .facing = engine.anglesOf(body.facing),
                    .size = @floatCast(body.size),
                    .velocity = @floatCast(body.velocity),
                    .spin = @floatCast(body.spin),
                    .mass = @floatCast(body.mass),
                    .is_fixed = body.isFixed,
                };
                count += 1;
            }
        }
        return room[0..count];
    }

    /// Those that may be bumped into there.
    pub fn findHeavies(self: Things, low: V3, high: V3, found: *physics.Heavies) void {
        var room: [most]Thing = undefined;
        for (self.between(low, high, &room)) |*thing| found.add(thing.heavy());
    }

    pub fn near(self: Things, low: V3, high: V3, found: *physics.Near) void {
        var room: [most]Thing = undefined;
        const things = self.between(low, high, &room);
        for (things, boxes[0..things.len]) |*thing, *box| box.* = thing.box();
        const around: physics.TurnedBoxes = .{ .list = boxes[0..things.len] };
        around.near(low, high, found);
    }

    pub fn distance(self: Things, from: V3, direction: V3, reach: f32) ?f32 {
        var room: [most]Thing = undefined;
        var nearest = reach;
        const end = from + direction * splat(reach);
        for (self.between(@min(from, end), @max(from, end), &room)) |*thing| {
            const along = math.dot(thing.position - from, direction);
            const passes_at = from + direction * splat(math.clamp(along, 0, reach));
            if (!mayTouch(thing.position, thing.size, passes_at, passes_at)) continue;

            const box = thing.box();
            const alone: physics.TurnedBoxes = .{ .list = (&box)[0..1] };
            nearest = alone.distance(from, direction, nearest) orelse continue;
        }
        return if (nearest < reach) nearest else null;
    }

    /// Whatever stands in somebody's way there, but not what they stand on. As many as fit into `touched`.
    pub fn leanedOn(self: Things, by: engine.Walk, direction: V3, touched: []Thing) []const Thing {
        const size = by.size - V3{ 0.02, 0.1, 0.02 };
        const place = by.to + direction * splat(lean);
        var room: [most]Thing = undefined;
        var count: usize = 0;
        for (self.between(place - size, place + size, &room)) |thing| {
            if (count == touched.len) break;
            const box = thing.box();
            var found: physics.Near = .{};
            const alone: physics.TurnedBoxes = .{ .list = (&box)[0..1] };
            alone.near(place - size, place + size, &found);
            if (!found.touches(place, size)) continue;
            touched[count] = thing;
            count += 1;
        }
        return touched[0..count];
    }

    /// What somebody stands on with those feet.
    pub fn below(self: Things, feet: V3) ?Thing {
        const size: V3 = .{ 0.3, 0.25, 0.3 };
        var room: [most]Thing = undefined;
        for (self.between(feet - size, feet + size, &room)) |thing| {
            const box = thing.box();
            var found: physics.Near = .{};
            const alone: physics.TurnedBoxes = .{ .list = (&box)[0..1] };
            alone.near(feet - size, feet + size, &found);
            if (found.touches(feet, size)) return thing;
        }
        return null;
    }

    /// For the engine.
    pub fn copyTo(self: Things, room: []TurnedBox) usize {
        var known: [most]Thing = undefined;
        const things = self.between(-everywhere, everywhere, &known);
        const count = @min(things.len, room.len);
        for (things[0..count], room[0..count]) |*thing, *box| box.* = thing.box();
        self.findVisitors(room[0..count]);
        return count;
    }

    fn findVisitors(self: Things, boxes_of_things: []TurnedBox) void {
        inline for (engine.entities) |Known| if (comptime !hasBody(Known)) {
            const pool = self.world.pool(Known);
            for (&pool.places, 0..) |*place, slot| {
                if (!place.isThere()) continue;
                const visitor = engine.boundsOf(Known, pool.at(slot)) orelse continue;
                const middle: V3 = @floatCast(visitor.center);
                const reach = @as(V3, @floatCast(visitor.size)) * splat(0.5) + splat(visit);
                for (boxes_of_things) |*box| {
                    const apart = @max(@as(V3, box.low) - middle, middle - @as(V3, box.high)) - reach;
                    if (@max(apart[0], apart[2]) < 0) box.has_visitor = true;
                }
            }
        };
    }
};
