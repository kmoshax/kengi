//! Finds the entities that hold a `Chassis`, for whoever may bump into one.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const chassis = @import("chassis.zig");
const parking = @import("parking.zig");
const Chassis = chassis.Chassis;
const Parking = @import("root").types.driving.Parking;
const TurnedBox = physics.TurnedBox;
const V3 = math.V3;
const splat = math.splat;

/// One name of an entity, and the field in it that is a `Chassis`, or may be one.
const Sort = struct { Known: type, field: []const u8, first: usize };

const sorts: []const Sort = found: {
    var found: []const Sort = &.{};
    var first = 0;
    for (engine.entities) |Known| {
        const info = @typeInfo(Known.Data).@"struct";
        for (info.field_names, info.field_types) |name, Field| {
            if (Field != Chassis and Field != ?Chassis) continue;
            found = found ++ .{Sort{ .Known = Known, .field = name, .first = first }};
            first += Known.max;
        }
    }
    break :found found;
};

const most: usize = total: {
    var sum = 0;
    for (sorts) |sort| sum += sort.Known.max;
    break :total sum;
};

/// All of them, as a part of the world.
pub const Vehicles = struct {
    world: *engine.World,

    /// Nobody bumps into themself. What nobody drives leaves it to whoever drives to bump into it, because their own computer has to know
    /// at once what follows from that.
    pub var asking: ?struct { number: i64, is_left: bool } = null;

    /// A bump that makes it so much faster ends its sleep.
    const wakes = 0.05;

    /// What was found last. It stays until somebody asks again.
    var boxes: [(most + parking.most) * physics.Heavy.most_boxes]TurnedBox = undefined;

    const everywhere: V3 = @splat(std.math.inf(f32));
    /// Around the eye. Farther away nobody sees what lies on one that nobody has touched.
    const shown_within = 40;

    pub fn now() Vehicles {
        return .{ .world = engine.current.others };
    }

    /// Calls `do(context, chassis, heavy)` for each that may reach into there.
    fn each(self: Vehicles, low: V3, high: V3, context: anytype, comptime do: anytype) void {
        inline for (sorts) |sort| {
            const pool = self.world.pool(sort.Known);
            const is_led = sort.Known.is_played;
            const is_left_alone = is_led and asking != null and asking.?.is_left;
            if (!is_left_alone) for (&pool.places, 0..) |*place, slot| {
                if (!place.isThere()) continue;
                const own = chassisIn(&@field(place.data, sort.field)) orelse continue;
                if (own.isGone or (asking != null and own.number == asking.?.number) or std.meta.eql(engine.current.who, pool.at(slot))) continue;

                const position: V3 = @floatCast(own.position);
                const nearest = @min(@max(position, low), high);
                if (math.length(position - nearest) <= chassis.knownMake(own.make).reach) do(context, own, chassis.heavyOf(own, sort.first + slot, place.life, is_led));
            };
        }
    }

    fn numberAsking() ?i64 {
        return if (asking) |one| one.number else null;
    }

    fn chassisIn(field: anytype) ?*Chassis {
        if (@TypeOf(field) == *Chassis) return field;
        return if (field.*) |*own| own else null;
    }

    /// The ones that nobody has touched, if the game has any.
    fn parkingOf(world: *engine.World) ?*Parking {
        inline for (engine.entities) |Known| {
            const info = @typeInfo(Known.Data).@"struct";
            inline for (info.field_names, info.field_types) |name, Field| if (Field == Parking) {
                for (&world.pool(Known).places) |*place| if (place.isThere()) return &@field(place.data, name);
            };
        }
        return null;
    }

    pub fn findHeavies(self: Vehicles, low: V3, high: V3, found: *physics.Heavies) void {
        self.each(low, high, found, struct {
            fn add(all: *physics.Heavies, _: *const Chassis, heavy: physics.Heavy) void {
                all.add(heavy);
            }
        }.add);
        if (parkingOf(self.world)) |parked| parking.each(parked, low, high, numberAsking(), most, found, physics.Heavies.add);
    }

    /// Somebody has bumped into one of them, wherever it is kept by now.
    pub fn jolt(heavy: physics.Heavy) void {
        const number = chassis.numberOf(&heavy);
        inline for (sorts) |sort| {
            for (&engine.now.*.pool(sort.Known).places) |*place| {
                if (!place.isThere()) continue;
                const own = chassisIn(&@field(place.data, sort.field)) orelse continue;
                if (own.number != number or own.isGone) continue;
                own.velocity += @as(V3, heavy.faster);
                own.spin += @as(V3, heavy.spun);
                if (math.length(@as(V3, heavy.faster)) > wakes) own.rests = 0;
                return;
            }
        }
        if (parkingOf(engine.now.*)) |parked| parking.strike(parked, @intCast(number), heavy);
    }

    fn boxesBetween(self: Vehicles, low: V3, high: V3) physics.TurnedBoxes {
        var list = self.movedBoxesBetween(low, high);
        if (parkingOf(self.world)) |parked| parking.each(parked, low, high, numberAsking(), most, &list, addBoxes);
        return .{ .list = list.items };
    }

    /// Without those that nobody has touched.
    fn movedBoxesBetween(self: Vehicles, low: V3, high: V3) std.ArrayList(TurnedBox) {
        var list: std.ArrayList(TurnedBox) = .initBuffer(&boxes);
        self.each(low, high, &list, struct {
            fn add(all: *std.ArrayList(TurnedBox), _: *const Chassis, heavy: physics.Heavy) void {
                addBoxes(all, heavy);
            }
        }.add);
        return list;
    }

    fn addBoxes(all: *std.ArrayList(TurnedBox), heavy: physics.Heavy) void {
        for (heavy.allBoxes(), 0..) |piece, number| {
            const box = all.addOneAssumeCapacity();
            box.* = heavy.turnedBox(piece);
            box.key += @intCast(number);
        }
    }

    pub fn near(self: Vehicles, low: V3, high: V3, found: *physics.Near) void {
        self.boxesBetween(low, high).near(low, high, found);
    }

    pub fn distance(self: Vehicles, from: V3, direction: V3, reach: f32) ?f32 {
        const end = from + direction * splat(reach);
        const moved: physics.TurnedBoxes = .{ .list = self.movedBoxesBetween(@min(from, end), @max(from, end)).items };
        const nearest = moved.distance(from, direction, reach);
        const parked = parkingOf(self.world) orelse return nearest;
        return parking.distance(parked, from, direction, nearest orelse reach, numberAsking()) orelse nearest;
    }

    /// How fast that moves on which somebody stands with those feet.
    pub fn speedBelow(self: Vehicles, feet: V3) ?V3 {
        const Standing = struct {
            feet: V3,
            speed: ?V3 = null,

            fn look(standing: *@This(), own: *const Chassis, heavy: physics.Heavy) void {
                const size: V3 = .{ 0.3, 0.25, 0.3 };
                for (heavy.allBoxes()) |piece| {
                    const box = heavy.turnedBox(piece);
                    const alone: physics.TurnedBoxes = .{ .list = (&box)[0..1] };
                    var found: physics.Near = .{};
                    alone.near(standing.feet - size, standing.feet + size, &found);
                    if (found.touches(standing.feet, size)) standing.speed = chassis.velocityAt(own, standing.feet);
                }
            }
        };
        var standing: Standing = .{ .feet = feet };
        self.each(feet, feet, &standing, Standing.look);
        return standing.speed;
    }

    /// The shortest way out of all that somebody of this size stands in there. Nothing when they stand in none, or a wall is in that way.
    pub fn madeWay(self: Vehicles, at: V3, size: V3) ?@Vector(3, f64) {
        const half = size * splat(0.5);
        var place = at;
        for (self.boxesBetween(at - half, at + half).list) |*box| place += wayOut(box, place, half) orelse continue;
        const is_same = @reduce(.And, place == at);
        if (is_same or !physics.hasRoom(engine.withoutEntities(), place, size)) return null;
        return place;
    }

    /// Through the side that is nearest, but never down.
    fn wayOut(box: *const TurnedBox, at: V3, half: V3) ?V3 {
        const a_little = 0.01;
        var shortest = std.math.inf(f32);
        var way: V3 = @splat(0);
        for (box.planes) |plane| {
            const normal: V3 = plane.normal;
            const inside = plane.far + math.dot(@abs(normal), half) - math.dot(normal, at);
            if (inside <= a_little) return null;
            if (normal[1] < -0.3 or inside >= shortest) continue;
            shortest = inside;
            way = normal * splat(inside);
        }
        return way;
    }

    /// For the engine.
    pub fn copyTo(self: Vehicles, room: []TurnedBox) usize {
        var list = self.movedBoxesBetween(-everywhere, everywhere);
        const eye: V3 = engine.shared.*.camera.position;
        if (parkingOf(self.world)) |parked| parking.each(parked, eye - splat(shown_within), eye + splat(shown_within), null, most, &list, addBoxes);
        const count = @min(list.items.len, room.len);
        @memcpy(room[0..count], list.items[0..count]);
        for (room[0..count]) |*box| box.has_visitor = true;
        return count;
    }
};
