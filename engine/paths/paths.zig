//! Ways through a map on foot. Somebody walks from the starting places in eight directions, just as people really move there, and goes on
//! from wherever that leads. So stairs, doors, jumps and drops need no rules of their own. In a map that is too large for that, the places
//! are marked, and they only go straight from one to the next.
const std = @import("std");
const math = @import("math");
const Region = @import("scene").Region;
const Solids = @import("scene").Solids;
const explorer = @import("explorer.zig");
const Feet = @import("feet.zig").Feet;
const home = @import("home.zig");
const Search = @import("search.zig").Search;
pub const Trace = @import("search.zig").Trace;
const Route = @import("search.zig").Route;
const V3 = math.V3;

pub const Stride = @import("feet.zig").Stride;
pub const Together = explorer.Together;
const Way = @import("feet.zig").Way;

/// More of them than this are not looked for.
pub const most_spots = 1_500_000;
/// Two spots are never nearer to each other than this.
pub const nearest_spots = 0.3;

/// What follows from how far the spots are apart.
pub const Scale = struct {
    /// The side of the columns that they are looked up in.
    column: f32,
    /// People on two floors are at least this far apart.
    floor: f32,
    /// How far from a spot somebody may be who asks for a way.
    asker: f32,
    /// Whoever is further beside the way than this has lost it.
    lost: f32,
    /// So near to a spot is at it.
    arrived: f32,

    const walked: Scale = .{ .column = Feet.apart, .floor = 0.6, .asker = 2.5, .lost = 2.5, .arrived = 0.35 };
    /// Marks have one floor only.
    const marked: Scale = .{ .column = 8, .floor = std.math.inf(f32), .asker = 30, .lost = 4, .arrived = 1.2 };
};

/// Where one can go from a spot in one direction.
pub const Link = struct {
    to: u32 = nowhere,
    way: Way = .walks,

    pub const nowhere = std.math.maxInt(u32);
};

pub const directions = Feet.directions.len;

/// Where somebody can stand. The place is the middle of their body.
pub const Spot = struct {
    place: [3]f32,
    links: [directions]Link = @splat(.{}),
    /// The next one in the same column.
    below: u32 = Link.nowhere,
};

/// What is asked next: where to go now, whether only a jump leads there, and how long the whole way still is.
pub const Step = extern struct { place: [3]f32, left: f32, leaps: bool };

/// All that is needed to find ways.
pub const Looking = struct {
    map: Solids,
    stride: Stride,
    ladders: [*]const Region,
    ladder_count: usize,
    starts: [*]const [3]f32,
    start_count: usize,
    /// The starts are so many and so near to each other that nobody needs any other spot.
    are_all: bool,
};

pub const Paths = struct {
    gpa: std.mem.Allocator,
    feet: Feet,
    /// All spots are marked on the map.
    are_marked: bool,
    scale: Scale,
    spots: std.ArrayList(Spot) = .empty,
    columns: std.AutoHashMapUnmanaged(Column, u32) = .empty,
    search: Search = .{},
    /// The spots where nobody is ever caught.
    home: []const u32 = &.{},
    /// How many new ways are still looked for at this moment. Whoever comes too late asks again.
    searches_left: u32 = searches_at_once,

    const searches_at_once = 2;

    const Column = struct { x: i32, z: i32 };

    /// The ladders stay where they are for as long as this is used, as the map does.
    pub fn init(gpa: std.mem.Allocator, map: Solids, ladders: []const Region, stride: Stride, are_marked: bool) Paths {
        return .{ .gpa = gpa, .are_marked = are_marked, .scale = if (are_marked) .marked else .walked, .feet = .{ .map = map, .ladders = ladders, .stride = stride } };
    }

    pub fn free(self: *Paths) void {
        self.search.free(self.gpa);
        self.gpa.free(self.home);
        self.columns.deinit(self.gpa);
        self.spots.deinit(self.gpa);
    }

    /// Finds everything that can be reached from these places.
    pub fn explore(self: *Paths, places: []const [3]f32, together: Together) !void {
        for (places) |place| try self.begin(place);
        const starts = try self.gpa.alloc(u32, self.spots.items.len);
        defer self.gpa.free(starts);
        for (starts, 0..) |*start, number| start.* = @intCast(number);

        if (self.are_marked) explorer.join(self, together) else try explorer.explore(self, together);
        self.home = try home.find(self.gpa, self.spots.items, starts);
    }

    fn begin(self: *Paths, place: V3) !void {
        if (!self.feet.stand(place)) return;
        const ground = self.feet.fallen(place) orelse return;
        if (self.spotAt(ground, nearest_spots) == null) _ = try self.add(ground);
    }

    pub fn add(self: *Paths, place: V3) !u32 {
        const number: u32 = @intCast(self.spots.items.len);
        const column = try self.columns.getOrPutValue(self.gpa, self.columnOf(place), Link.nowhere);
        try self.spots.append(self.gpa, .{ .place = place, .below = column.value_ptr.* });
        column.value_ptr.* = number;
        return number;
    }

    /// The nearest one on the same floor, no further away than `reach`.
    pub fn spotAt(self: *const Paths, place: V3, reach: f32) ?u32 {
        var nearest: [1]Near = undefined;
        return if (self.spotsNear(place, reach, &nearest).len == 0) null else nearest[0].spot;
    }

    pub const Near = struct { spot: u32, far: f32 };

    /// The nearest ones on the same floor, as many as there is room for, and the nearest first.
    pub fn spotsNear(self: *const Paths, place: V3, reach: f32, room: []Near) []const Near {
        const wide: i32 = @intFromFloat(@ceil(reach / self.scale.column));
        const middle = self.columnOf(place);
        var found: usize = 0;

        var x = middle.x - wide;
        while (x <= middle.x + wide) : (x += 1) {
            var z = middle.z - wide;
            while (z <= middle.z + wide) : (z += 1) {
                var number = self.columns.get(.{ .x = x, .z = z }) orelse continue;
                while (number != Link.nowhere) : (number = self.spots.items[number].below) {
                    const way = @as(V3, self.spots.items[number].place) - place;
                    const far = flat(way);
                    const limit = if (found == room.len) room[found - 1].far else reach;
                    if (far >= limit or @abs(way[1]) > self.scale.floor) continue;

                    if (found < room.len) found += 1;
                    var at = found - 1;
                    while (at > 0 and room[at - 1].far > far) : (at -= 1) room[at] = room[at - 1];
                    room[at] = .{ .spot = number, .far = far };
                }
            }
        }
        return room[0..found];
    }

    /// The next moment has come.
    pub fn goOn(self: *Paths) void {
        self.searches_left = searches_at_once;
    }

    /// Where `who` goes now to get to a place. Nothing when no way leads there.
    pub fn step(self: *Paths, who: usize, from: V3, to: V3) !?Step {
        const goal = self.goalAt(to) orelse return null;
        const route = try self.search.routeOf(self.gpa, who);
        if (route.isHopeless(goal)) return null;
        if (!route.leadsTo(goal) or !route.follow(self, from) or !self.isOpen(route, from)) {
            if (self.searches_left == 0) return null;
            self.searches_left -= 1;
            const start = self.startFrom(from) orelse return null;
            if (!try self.search.find(self.gpa, self.spots.items, start, goal, route)) return null;
            _ = route.follow(self, from);
        }
        return if (self.feet.stand(from)) route.next(self, from) else null;
    }

    /// Marks are so far apart that something can be between somebody and the next one, after they were pushed aside.
    fn isOpen(self: *Paths, route: *const Route, from: V3) bool {
        return !self.are_marked or self.feet.goesTo(from, self.spots.items[route.spots.items[route.at]].place);
    }

    /// So many marks are tried when the nearest ones are behind a wall.
    const tried = 4;

    /// Where a way ends that leads to a place.
    fn goalAt(self: *const Paths, place: V3) ?u32 {
        if (!self.are_marked) return self.spotAt(place, self.scale.asker);

        var room: [tried]Near = undefined;
        const near = self.spotsNear(place, self.scale.asker, &room);
        for (near) |one| if (self.feet.sees(place, self.spots.items[one.spot].place)) return one.spot;
        return if (near.len == 0) null else near[0].spot;
    }

    /// Where a way begins for whoever is at a place.
    fn startFrom(self: *Paths, place: V3) ?u32 {
        if (!self.are_marked) return self.spotAt(place, self.scale.asker);

        var room: [tried]Near = undefined;
        for (self.spotsNear(place, self.scale.asker, &room)) |one| if (self.feet.goesTo(place, self.spots.items[one.spot].place)) return one.spot;
        return null;
    }

    /// What to `recall` in another program, so that everybody goes on along their way.
    pub fn traceOf(self: *const Paths, who: usize) Trace {
        const routes = self.search.routes.items;
        return if (who < routes.len) routes[who].trace() else .{};
    }

    /// The map has to be the same.
    pub fn recall(self: *Paths, who: usize, trace: Trace) !void {
        const spots = self.spots.items;
        const route = try self.search.routeOf(self.gpa, who);
        if (trace.start < spots.len and trace.goal < spots.len) {
            const is_found = try self.search.find(self.gpa, spots, trace.start, trace.goal, route);
            if (is_found) route.at = @min(trace.at, route.spots.items.len - 1);
        }
        if (trace.hopeless < spots.len) route.hopeless = trace.hopeless;
    }

    /// Some place from which everybody comes back, for whoever wants to go anywhere.
    pub fn somewhere(self: *const Paths, number: u64) ?[3]f32 {
        if (self.home.len == 0) return null;
        return self.spots.items[self.home[std.hash.int(number) % self.home.len]].place;
    }

    fn columnOf(self: *const Paths, place: V3) Column {
        return .{ .x = @intFromFloat(@floor(place[0] / self.scale.column)), .z = @intFromFloat(@floor(place[2] / self.scale.column)) };
    }
};

pub fn flat(way: V3) f32 {
    return @sqrt(way[0] * way[0] + way[2] * way[2]);
}
