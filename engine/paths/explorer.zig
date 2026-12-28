//! Finds out everything that can be reached, with many threads. What comes out is the same however many there are: they only try steps, and
//! one alone writes down where those lead.
const std = @import("std");
const math = @import("math");
const Arrival = @import("feet.zig").Arrival;
const Feet = @import("feet.zig").Feet;
const paths = @import("paths.zig");
const Link = paths.Link;
const Paths = paths.Paths;
const Spot = paths.Spot;
const V3 = math.V3;

/// So many spots are left at once.
const at_once = 4096;
/// A thread takes so many of them at a time.
const handful = 16;

/// Does the same on several threads at once, and comes back when all are done. Whoever asks for ways has to bring it, because a part of a
/// program that is compiled by itself cannot begin threads.
pub const Together = *const fn (do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) callconv(.c) void;

/// All steps from one spot.
const Tries = struct {
    arrivals: [paths.directions]?Arrival = @splat(null),
    /// Whether they lead to a spot that was known, and somebody still has to see that one can walk to its middle.
    is_doubtful: [paths.directions]bool = @splat(false),
};

pub fn explore(known: *Paths, together: Together) !void {
    const tries = try known.gpa.alloc(Tries, at_once);
    defer known.gpa.free(tries);

    var first: usize = 0;
    while (first < known.spots.items.len) {
        const count = @min(at_once, known.spots.items.len - first);
        var work: Work = .{ .known = known, .first = first, .count = count, .tries = tries[0..count] };
        work.share(together, tryAll);
        for (work.tries, first..) |*tried, spot| try writeDown(known, tried, spot);
        work.share(together, checkDoubts);
        first += count;
    }
    if (first == paths.most_spots) std.log.warn("the map has more places to stand than {d}, so some ways are not known", .{first});
}

/// Finds out where one comes from each spot by going straight on, when all are marked on the map.
pub fn join(known: *Paths, together: Together) void {
    var work: Work = .{ .known = known, .count = known.spots.items.len };
    work.share(together, goStraight);
}

/// To the nearest one on each side that nothing stands before. Every spot is looked at by one thread only, so all may write.
fn goStraight(work: *Work, feet: *Feet, number: usize) void {
    const spots = work.known.spots.items;
    const spot = &spots[number];
    var room: [512]Paths.Near = undefined;
    for (work.known.spotsNear(spot.place, work.known.scale.asker, &room)) |near| {
        if (near.spot == number) continue;
        const there = spots[near.spot].place;
        const link = &spot.links[Feet.directionTo(spot.place, there)];
        if (link.to == Link.nowhere and feet.goesTo(spot.place, there)) link.to = near.spot;
    }
}

const Work = struct {
    known: *const Paths,
    first: usize = 0,
    count: usize,
    tries: []Tries = &.{},
    next: std.atomic.Value(usize) = .init(0),

    fn share(self: *Work, together: Together, comptime do: fn (*Work, *Feet, usize) void) void {
        self.next.store(0, .monotonic);
        const worker = struct {
            fn run(with: *anyopaque) callconv(.c) void {
                const work: *Work = @ptrCast(@alignCast(with));
                var feet = work.known.feet;
                while (true) {
                    const from = work.next.fetchAdd(handful, .monotonic);
                    if (from >= work.count) return;
                    for (from..@min(from + handful, work.count)) |number| do(work, &feet, number);
                }
            }
        };

        if (self.count <= handful) worker.run(self) else together(worker.run, self);
    }
};

fn tryAll(work: *Work, feet: *Feet, number: usize) void {
    const tried = &work.tries[number];
    tried.* = .{};
    const from = work.known.spots.items[work.first + number].place;
    if (!feet.stand(from)) return;
    for (&tried.arrivals, 0..) |*arrival, direction| arrival.* = feet.go(from, direction);
}

fn writeDown(known: *Paths, tried: *Tries, spot: usize) !void {
    for (tried.arrivals, 0..) |maybe, direction| {
        const arrival = maybe orelse continue;
        const old = known.spotAt(arrival.place, paths.nearest_spots);
        if (old == null and known.spots.items.len == paths.most_spots) continue;

        const to = old orelse try known.add(arrival.place);
        if (to == spot) continue;
        tried.is_doubtful[direction] = old != null;
        known.spots.items[spot].links[direction] = .{ .to = to, .way = arrival.way };
    }
}

/// Every spot is looked at by one thread only, so all may write.
fn checkDoubts(work: *Work, feet: *Feet, number: usize) void {
    const tried = &work.tries[number];
    const spots = work.known.spots.items;
    const spot = &spots[work.first + number];
    if (std.mem.indexOfScalar(bool, &tried.is_doubtful, true) == null or !feet.stand(spot.place)) return;

    for (tried.arrivals, tried.is_doubtful, &spot.links) |arrival, is_doubtful, *link| {
        if (is_doubtful and !feet.canWalk(arrival.?.place, spots[link.to].place)) link.* = .{};
    }
}
