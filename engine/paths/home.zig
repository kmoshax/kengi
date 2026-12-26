//! The part of a map where every place can be reached from every other one, so that nobody is sent where they do not come back from.
const std = @import("std");
const paths = @import("paths.zig");
const Link = paths.Link;
const Spot = paths.Spot;

/// Around the start from which it is largest. Gives the numbers of the spots in it.
pub fn find(gpa: std.mem.Allocator, spots: []const Spot, starts: []const u32) ![]const u32 {
    var looking: Looking = try .init(gpa, spots);
    defer looking.free();

    var home: std.ArrayList(u32) = .empty;
    errdefer home.deinit(gpa);
    for (starts) |start| {
        const was_inside = std.mem.indexOfScalar(u32, home.items, start) != null;
        if (was_inside) continue;

        try looking.reachAll(start);
        try looking.comeBackTo(start);
        if (looking.countOfBoth() <= home.items.len) continue;

        home.clearRetainingCapacity();
        for (looking.reached, looking.returns, 0..) |reached, returns, spot| if (reached and returns) try home.append(gpa, @intCast(spot));
    }
    return home.toOwnedSlice(gpa);
}

const Looking = struct {
    gpa: std.mem.Allocator,
    spots: []const Spot,
    /// Who leads to each spot: those of the first come first, and `first_ways[spot]` says where they begin.
    ways_back: []u32,
    first_ways: []u32,
    reached: []bool,
    returns: []bool,
    open: std.ArrayList(u32) = .empty,

    fn init(gpa: std.mem.Allocator, spots: []const Spot) !Looking {
        const first_ways = try gpa.alloc(u32, spots.len + 1);
        errdefer gpa.free(first_ways);
        @memset(first_ways, 0);
        for (spots) |*spot| for (spot.links) |link| if (link.to != Link.nowhere) {
            first_ways[link.to + 1] += 1;
        };
        for (first_ways[1..], first_ways[0..spots.len]) |*next, before| next.* += before;

        const ways_back = try gpa.alloc(u32, first_ways[spots.len]);
        errdefer gpa.free(ways_back);
        const written = try gpa.alloc(u32, spots.len);
        defer gpa.free(written);
        @memset(written, 0);
        for (spots, 0..) |*spot, from| for (spot.links) |link| if (link.to != Link.nowhere) {
            ways_back[first_ways[link.to] + written[link.to]] = @intCast(from);
            written[link.to] += 1;
        };

        const reached = try gpa.alloc(bool, spots.len);
        errdefer gpa.free(reached);
        const returns = try gpa.alloc(bool, spots.len);
        return .{ .gpa = gpa, .spots = spots, .ways_back = ways_back, .first_ways = first_ways, .reached = reached, .returns = returns };
    }

    fn free(self: *Looking) void {
        self.open.deinit(self.gpa);
        inline for (.{ self.first_ways, self.ways_back, self.reached, self.returns }) |list| self.gpa.free(list);
    }

    fn reachAll(self: *Looking, start: u32) !void {
        try self.begin(self.reached, start);
        while (self.open.pop()) |spot| {
            for (self.spots[spot].links) |link| if (link.to != Link.nowhere) try self.visit(self.reached, link.to);
        }
    }

    fn comeBackTo(self: *Looking, start: u32) !void {
        try self.begin(self.returns, start);
        while (self.open.pop()) |spot| {
            for (self.ways_back[self.first_ways[spot]..self.first_ways[spot + 1]]) |from| try self.visit(self.returns, from);
        }
    }

    fn begin(self: *Looking, seen: []bool, start: u32) !void {
        @memset(seen, false);
        try self.visit(seen, start);
    }

    fn visit(self: *Looking, seen: []bool, spot: u32) !void {
        if (seen[spot]) return;
        seen[spot] = true;
        try self.open.append(self.gpa, spot);
    }

    fn countOfBoth(self: *const Looking) usize {
        var count: usize = 0;
        for (self.reached, self.returns) |reached, returns| count += @intFromBool(reached and returns);
        return count;
    }
};
