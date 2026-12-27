//! Vehicles that have stood at the places of the map since the match began, and that nobody has touched. All that is told of them is
//! which ones are gone, so there may be thousands.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const math = @import("math");
const physics = @import("physics");
const chassis = @import("chassis.zig");
const V3 = math.V3;
const splat = math.splat;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

const Parking = @import("root").types.driving.Parking;
const Parked = @import("root").types.driving.Parked;

pub const most = 64 * @typeInfo(@FieldType(Parking, "taken")).array.len;
const longest_name = @typeInfo(@FieldType(@TypeOf(engine.shared.*.pieces.map.places.all()[0]), "name")).array.len;

const Stand = struct {
    make: chassis.Make,
    /// From 1 on, in the order of the map.
    number: u32,
    /// The ground below its middle.
    ground: V3,
    yaw: f32,
    /// The middle of its weight.
    middle: V3,
    reach: f32,
};

const Name = struct { text: [longest_name]u8, length: usize, make: chassis.Make };

var names: std.ArrayList(Name) = .initBuffer(&name_room);
var name_room: [chassis.most_makes]Name = undefined;

/// From west to east.
var stands: std.ArrayList(Stand) = .initBuffer(&stand_room);
var stand_room: [most]Stand = undefined;
/// Where each number is in there.
var numbered: [most]u16 = undefined;
/// So many places the map had when they were read.
var places_read: ?usize = null;
var widest: f32 = 0;

/// One of this kind stands wherever the map has a place with that name.
pub fn standAt(name: []const u8, make: chassis.Make) void {
    if (name.len > longest_name) std.debug.panic("a place on a map has a name of up to {d} letters, and \"{s}\" is longer", .{ longest_name, name });
    var known: Name = .{ .text = undefined, .length = name.len, .make = make };
    @memcpy(known.text[0..name.len], name);
    names.appendAssumeCapacity(known);
}

/// The map may be another one.
pub fn begin() void {
    places_read = null;
}

fn all() []const Stand {
    const places = engine.shared.*.pieces.map.places.all();
    if (places_read == places.len) return stands.items;
    places_read = places.len;

    stands.clearRetainingCapacity();
    widest = 0;
    for (places) |*place| {
        const make = makeNamed(std.mem.sliceTo(&place.name, 0)) orelse continue;
        if (stands.items.len == most) std.debug.panic("a map has room for {d} vehicles", .{most});
        const reach = chassis.knownMake(make).reach;
        const ground: V3 = place.position;
        stands.appendAssumeCapacity(.{
            .make = make,
            .number = @intCast(stands.items.len + 1),
            .ground = ground,
            .yaw = place.yaw,
            .middle = ground + math.rotation.turn(math.rotation.ry(place.yaw), chassis.placeOf(chassis.middleOf(make))),
            .reach = reach,
        });
        widest = @max(widest, reach);
    }
    std.mem.sort(Stand, stands.items, {}, struct {
        fn isWest(_: void, one: Stand, other: Stand) bool {
            return one.middle[0] < other.middle[0];
        }
    }.isWest);
    for (stands.items, 0..) |stand, place| numbered[stand.number - 1] = @intCast(place);
    return stands.items;
}

fn makeNamed(name: []const u8) ?chassis.Make {
    for (names.items) |*known| if (std.mem.eql(u8, known.text[0..known.length], name)) return known.make;
    return null;
}

/// Goes through those that may reach between two corners.
const Search = struct {
    parking: *const Parking,
    left: []const Stand,
    low: V3,
    high: V3,

    fn begin(parking: *const Parking, low: V3, high: V3) Search {
        const everyone = all();
        const first = std.sort.lowerBound(Stand, everyone, low[0] - widest, struct {
            fn compare(west: f32, stand: Stand) std.math.Order {
                return std.math.order(west, stand.middle[0]);
            }
        }.compare);
        return .{ .parking = parking, .left = everyone[first..], .low = low, .high = high };
    }

    fn next(self: *Search) ?*const Stand {
        while (self.left.len > 0) {
            const stand = &self.left[0];
            if (stand.middle[0] > self.high[0] + widest) return null;
            self.left = self.left[1..];
            const nearest = @min(@max(stand.middle, self.low), self.high);
            if (math.length(stand.middle - nearest) <= stand.reach and !isTaken(self.parking, stand.number)) return stand;
        }
        return null;
    }
};

fn isTaken(parking: *const Parking, number: u32) bool {
    const bit = number - 1;
    const word: u64 = @bitCast(parking.taken[bit / 64]);
    return word >> @intCast(bit % 64) & 1 != 0;
}

fn heavyOf(stand: *const Stand, first: usize) physics.Heavy {
    return chassis.heavyAt(stand.make, stand.number, .{
        .position = stand.middle,
        .rotation = math.rotation.ry(stand.yaw),
        .velocity = @splat(0),
        .spin = @splat(0),
    }, first + stand.number, 0);
}

/// Calls `do(context, heavy)` for each that may reach between these corners, but for the one that somebody takes away just now.
pub fn each(parking: *const Parking, low: V3, high: V3, but: ?i64, first: usize, context: anytype, comptime do: anytype) void {
    var search: Search = .begin(parking, low, high);
    while (search.next()) |stand| if (stand.number != but) do(context, heavyOf(stand, first));
}

/// Somebody has driven into it. The game hears of that in `takeStruck`.
pub fn strike(parking: *Parking, number: usize, heavy: physics.Heavy) void {
    const wakes = 0.02;
    const place = for (&parking.struck) |*struck| {
        if (struck.number == number or struck.number == 0) break struck;
    } else return;
    if (place.number == 0 and (math.length(@as(V3, heavy.faster)) < wakes or isTaken(parking, @intCast(number)))) return;

    if (place.number == 0) place.* = .{ .number = @intCast(number), .faster = @splat(0), .spun = @splat(0) };
    place.faster += @as(V3, heavy.faster);
    place.spun += @as(V3, heavy.spun);
}

pub fn parkedNear(parking: Parking, place: Place, reach: f64) core.List(Parked) {
    var found: core.List(Parked) = .{};
    const middle: V3 = @floatCast(place);
    const far: f32 = @floatCast(reach);
    var search: Search = .begin(&parking, middle - splat(far), middle + splat(far));
    while (search.next()) |stand| if (math.length(stand.middle - middle) <= far) found.append(parkedAt(stand));
    return found;
}

pub fn parkedOnWay(parking: Parking, from: Place, along: Place, reach: f64) ?struct { Parked, f64 } {
    const found = firstOnWay(&parking, @floatCast(from), @floatCast(along), @floatCast(reach), null) orelse return null;
    return .{ parkedAt(found.stand), found.distance };
}

/// How far away the first is on this way, but for the one that somebody takes away just now.
pub fn distance(parking: *const Parking, start: V3, way: V3, reach: f32, but: ?i64) ?f32 {
    return (firstOnWay(parking, start, way, reach, but) orelse return null).distance;
}

fn firstOnWay(parking: *const Parking, start: V3, way: V3, reach: f32, but: ?i64) ?struct { stand: *const Stand, distance: f32 } {
    const end = start + way * splat(reach);
    var nearest = reach;
    var found: ?*const Stand = null;

    var search: Search = .begin(parking, @min(start, end), @max(start, end));
    while (search.next()) |stand| {
        if (stand.number == but) continue;
        const past = std.math.clamp(math.dot(stand.middle - start, way), 0, nearest);
        if (math.length(start + way * splat(past) - stand.middle) > stand.reach) continue;
        const heavy = heavyOf(stand, 0);
        for (heavy.allBoxes()) |piece| {
            const box = heavy.turnedBox(piece);
            const alone: physics.TurnedBoxes = .{ .list = (&box)[0..1] };
            const far = alone.distance(start, way, nearest) orelse continue;
            if (far >= nearest) continue;
            nearest = far;
            found = stand;
        }
    }
    return .{ .stand = found orelse return null, .distance = nearest };
}

pub fn parkedNumbered(parking: Parking, number: i64) ?Parked {
    const parked = firstNumbered(number) orelse return null;
    return if (isTaken(&parking, @intCast(number))) null else parked;
}

pub fn firstNumbered(number: i64) ?Parked {
    const everyone = all();
    if (number < 1 or number > everyone.len) return null;
    return parkedAt(&everyone[numbered[@intCast(number - 1)]]);
}

pub fn placesToPark() i64 {
    return @intCast(all().len);
}

pub fn without(parking: Parking, number: i64) @FieldType(Parking, "taken") {
    var taken = parking.taken;
    const bit: u32 = @intCast(number - 1);
    const word: u64 = @bitCast(taken[bit / 64]);
    taken[bit / 64] = @bitCast(word | @as(u64, 1) << @intCast(bit % 64));
    return taken;
}

fn parkedAt(stand: *const Stand) Parked {
    return .{ .make = stand.make, .number = stand.number, .place = stand.ground, .yaw = stand.yaw };
}
