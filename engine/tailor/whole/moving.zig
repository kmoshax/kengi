//! How a face moves all points of a person: the shapes that it can take, and the faces of others.
const std = @import("std");
const hot = @import("hot");
const normals = @import("normals.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Mesh = @import("mesh.zig").Mesh;
const Point = vectors.Point;
const Polygons = @import("../scans/obj.zig").Polygons;
const V3 = vectors.V3;
const kept = vectors.kept;

/// Only those points that move, by their numbers. No move is longer than 1, which is the largest number of its type.
pub fn Moves(comptime Step: type) type {
    return struct {
        places: []const u32,
        steps: []const [3]Step,

        const Making = struct {
            places: std.ArrayList(u32) = .empty,
            steps: std.ArrayList([3]Step) = .empty,

            fn add(self: *Making, gpa: Allocator, place: usize, move: V3) !void {
                var steps: [3]Step = undefined;
                for (&steps, @as([3]f64, move)) |*step, value| {
                    step.* = @intFromFloat(@floor(std.math.clamp(value, -1, 1) * std.math.maxInt(Step) + 0.5));
                }
                try self.places.append(gpa, @intCast(place));
                try self.steps.append(gpa, steps);
            }

            fn done(self: *const Making) Moves(Step) {
                return .{ .places = self.places.items, .steps = self.steps.items };
            }
        };
    };
}

pub const Target = struct { positions: Moves(i16), normals: Moves(i8) };

/// The skin at rest, and how it moves for each target.
pub const Skin = struct {
    points: []const Point,
    normals: []const Point,
    polygons: [2]Polygons,
    moves: []const []const Point,
};

/// `targets` gets one for each of the moves of the skin.
pub const follow = hot.function("tailor.moving.follow", followNow);

fn followNow(gpa: Allocator, mesh: *const Mesh, skin: *const Skin, targets: []Target, helpers: together.Together) Allocator.Error!void {
    var following: Following = .{ .gpa = gpa, .mesh = mesh, .skin = skin, .targets = targets, .has_failed = .init(false) };
    together.each(helpers, targets.len, &following, Following.one);
    if (following.has_failed.load(.monotonic)) return error.OutOfMemory;
}

const Following = struct {
    gpa: Allocator,
    mesh: *const Mesh,
    skin: *const Skin,
    targets: []Target,
    has_failed: std.atomic.Value(bool),

    fn one(self: *Following, number: usize) void {
        self.targets[number] = self.targetOf(self.skin.moves[number]) catch return self.has_failed.store(true, .monotonic);
    }

    fn targetOf(self: *const Following, moves: []const Point) !Target {
        // Smaller moves, in metres, are left out.
        const least = 2e-5;
        const least_turn = 0.004;

        const turns = try self.turnsOf(moves);
        defer self.gpa.free(turns);
        var positions: Moves(i16).Making = .{};
        var directions: Moves(i8).Making = .{};
        for (self.mesh.vertices, 0..) |*vertex, i| {
            const move = vertex.moved(moves);
            if (vectors.length(move) < least) continue;
            try positions.add(self.gpa, i, move);

            if (i >= self.mesh.skin_end) continue;
            const turn = vertex.moved(turns);
            if (vectors.length(turn) >= least_turn) try directions.add(self.gpa, i, turn);
        }
        return .{ .positions = positions.done(), .normals = directions.done() };
    }

    /// How the normals of the skin change.
    fn turnsOf(self: *const Following, moves: []const Point) ![]const Point {
        const moved = try self.gpa.alloc(Point, moves.len);
        defer self.gpa.free(moved);
        for (moved, self.skin.points, moves) |*to, point, move| to.* = kept(vectors.from(point) + vectors.from(move));

        const turns = try self.gpa.alloc(Point, moves.len);
        normals.find(turns, moved, &self.skin.polygons);
        for (turns, self.skin.normals) |*turn, resting| turn.* = kept(vectors.from(turn.*) - vectors.from(resting));
        return turns;
    }
};
