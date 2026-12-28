//! The shortest way from one spot to another (A*, by Hart, Nilsson and Raphael, 1968), and somebody who follows it.
const std = @import("std");
const math = @import("math");
const paths = @import("paths.zig");
const Way = @import("feet.zig").Way;
const Paths = paths.Paths;
const Spot = paths.Spot;
const Link = paths.Link;
const Step = paths.Step;
const flat = paths.flat;
const V3 = math.V3;

/// A jump takes as long as so many metres more, and a ladder that long for each of its own.
const leap_cost = 2;
const climb_cost = 1;
/// Every direction in which a spot has no way out makes it so much longer, so nobody goes along walls and edges without need.
const crowded_cost = 0.06;

pub const Search = struct {
    /// Of every spot, from the last search that came to it.
    notes: std.ArrayList(Note) = .empty,
    count: u32 = 0,
    open: std.PriorityQueue(Open, void, Open.compare) = .empty,
    routes: std.ArrayList(Route) = .empty,

    const Note = struct { search: u32 = 0, from: u32 = Link.nowhere, cost: f32 = 0 };
    const Open = struct {
        spot: u32,
        cost: f32,
        /// With what is left at least.
        whole: f32,

        fn compare(_: void, a: Open, b: Open) std.math.Order {
            return std.math.order(a.whole, b.whole);
        }
    };

    pub fn free(self: *Search, gpa: std.mem.Allocator) void {
        for (self.routes.items) |*route| route.spots.deinit(gpa);
        self.routes.deinit(gpa);
        self.open.deinit(gpa);
        self.notes.deinit(gpa);
    }

    pub fn routeOf(self: *Search, gpa: std.mem.Allocator, who: usize) !*Route {
        while (self.routes.items.len <= who) try self.routes.append(gpa, .{});
        return &self.routes.items[who];
    }

    /// Gives whether there is a way.
    pub fn find(self: *Search, gpa: std.mem.Allocator, spots: []const Spot, start: u32, goal: u32, route: *Route) !bool {
        try self.notes.appendNTimes(gpa, .{}, spots.len - self.notes.items.len);
        self.count += 1;
        self.open.clearRetainingCapacity();
        route.spots.clearRetainingCapacity();
        route.at = 0;
        route.hopeless = null;

        try self.reach(gpa, spots, .{ .to = start }, Link.nowhere, 0, goal);
        while (self.open.pop()) |next| {
            if (next.spot == goal) {
                try self.writeDown(gpa, goal, route);
                return true;
            }
            const is_old = next.cost > self.notes.items[next.spot].cost;
            if (is_old) continue;

            const spot = &spots[next.spot];
            var crowded: f32 = 0;
            for (spot.links) |link| crowded += if (link.to == Link.nowhere) crowded_cost else 0;
            for (spot.links) |link| {
                if (link.to == Link.nowhere) continue;
                const far = math.length(@as(V3, spots[link.to].place) - @as(V3, spot.place));
                const harder: f32 = switch (link.way) {
                    .walks => 0,
                    .leaps => leap_cost,
                    .climbs => far * climb_cost,
                };
                const cost = next.cost + far * (1 + crowded) + harder;
                try self.reach(gpa, spots, link, next.spot, cost, goal);
            }
        }
        route.hopeless = goal;
        return false;
    }

    fn reach(self: *Search, gpa: std.mem.Allocator, spots: []const Spot, link: Link, from: u32, cost: f32, goal: u32) !void {
        const note = &self.notes.items[link.to];
        const is_known = note.search == self.count and note.cost <= cost;
        if (is_known) return;

        note.* = .{ .search = self.count, .from = from, .cost = cost };
        const left = math.length(@as(V3, spots[goal].place) - @as(V3, spots[link.to].place));
        try self.open.push(gpa, .{ .spot = link.to, .cost = cost, .whole = cost + left });
    }

    fn writeDown(self: *const Search, gpa: std.mem.Allocator, goal: u32, route: *Route) !void {
        var spot = goal;
        while (spot != Link.nowhere) : (spot = self.notes.items[spot].from) try route.spots.append(gpa, spot);
        std.mem.reverse(u32, route.spots.items);
    }
};

/// All that has to be known about a route to find the same one again.
pub const Trace = extern struct { start: u32 = Link.nowhere, goal: u32 = Link.nowhere, at: u32 = 0, hopeless: u32 = Link.nowhere };

pub const Route = struct {
    spots: std.ArrayList(u32) = .empty,
    /// Which of them comes next.
    at: usize = 0,
    /// No way leads there.
    hopeless: ?u32 = null,

    /// So many spots ahead somebody looks for a straight way.
    const ahead = 4;

    pub fn trace(self: *const Route) Trace {
        const hopeless = self.hopeless orelse Link.nowhere;
        const spots = self.spots.items;
        if (spots.len == 0) return .{ .hopeless = hopeless };
        return .{ .start = spots[0], .goal = spots[spots.len - 1], .at = @intCast(self.at), .hopeless = hopeless };
    }

    pub fn isHopeless(self: *const Route, goal: u32) bool {
        return self.hopeless != null and self.hopeless.? == goal;
    }

    pub fn leadsTo(self: *const Route, goal: u32) bool {
        const spots = self.spots.items;
        return spots.len > 0 and spots[spots.len - 1] == goal;
    }

    /// Goes on along the route as far as somebody has come. Gives false when they are not on it any more.
    pub fn follow(self: *Route, known: *const Paths, from: V3) bool {
        const spots = self.spots.items;
        self.takeShortcut(known, from);
        while (self.at + 1 < spots.len and self.isPast(known, from)) self.at += 1;
        return !self.isLost(known, from);
    }

    fn isLost(self: *const Route, known: *const Paths, from: V3) bool {
        const next_spot = placeOf(known, self.spots.items[self.at]);
        if (self.at == 0) return flat(next_spot - from) > known.scale.asker;

        const before = placeOf(known, self.spots.items[self.at - 1]);
        const along = (next_spot - before) * V3{ 1, 0, 1 };
        const part = math.clamp(math.dot(from - before, along) / @max(math.dot(along, along), 1e-6), 0, 1);
        return flat(before + along * math.splat(part) - from) > known.scale.lost;
    }

    /// Whoever walks straight ahead leaves out some spots.
    fn takeShortcut(self: *Route, known: *const Paths, from: V3) void {
        for (self.at..@min(self.at + 1 + ahead, self.spots.items.len)) |number| {
            const way = placeOf(known, self.spots.items[number]) - from;
            if (flat(way) < known.scale.arrived and @abs(way[1]) < known.scale.floor) self.at = number;
        }
    }

    fn isPast(self: *const Route, known: *const Paths, from: V3) bool {
        const here = placeOf(known, self.spots.items[self.at]);
        const after = placeOf(known, self.spots.items[self.at + 1]);
        const is_on_floor = @abs(from[1] - here[1]) < known.scale.floor;
        const is_nearer_to_next = flat(after - from) < flat(after - here);
        return is_on_floor and (flat(here - from) < known.scale.arrived or is_nearer_to_next and !known.are_marked);
    }

    pub fn next(self: *const Route, known: *const Paths, from: V3) Step {
        const spots = self.spots.items;
        const place = placeOf(known, spots[self.at]);
        const way = if (self.at > 0) self.wayTo(known, self.at) else .walks;
        return .{
            .place = if (way == .walks and !known.are_marked) self.straightAhead(known, from) orelse place else place,
            .left = flat(place - from) + self.lengthAhead(known),
            .leaps = way == .leaps,
        };
    }

    fn lengthAhead(self: *const Route, known: *const Paths) f32 {
        var length: f32 = 0;
        const ahead_of_next = self.spots.items[self.at..];
        for (ahead_of_next[0 .. ahead_of_next.len - 1], ahead_of_next[1..]) |one, other| length += flat(placeOf(known, other) - placeOf(known, one));
        return length;
    }

    /// The furthest spot that is reached without a turn.
    fn straightAhead(self: *const Route, known: *const Paths, from: V3) ?V3 {
        var best: ?V3 = null;
        for (self.at + 1..@min(self.at + 1 + ahead, self.spots.items.len)) |number| {
            const place = placeOf(known, self.spots.items[number]);
            if (self.wayTo(known, number) != .walks or !known.feet.canWalk(from, place)) break;
            best = place;
        }
        return best;
    }

    fn wayTo(self: *const Route, known: *const Paths, number: usize) Way {
        const from = &known.spots.items[self.spots.items[number - 1]];
        for (from.links) |link| if (link.to == self.spots.items[number]) return link.way;
        return .walks;
    }

    fn placeOf(known: *const Paths, spot: u32) V3 {
        return known.spots.items[spot].place;
    }
};
