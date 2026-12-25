//! The triangles of everything that plants are made of. Each pattern has many blades, leaves or sticks at once.
const std = @import("std");
const Draw = @import("shaders").Draw;
const plants = @import("plants");
const layout = plants.layout;
const Drawn = layout.Drawn;

/// One after the other, in the order of `Drawn`.
pub const Patterns = struct {
    indices: []u32,
    draws: [layout.drawn_count]Draw,

    pub fn init(gpa: std.mem.Allocator) !Patterns {
        var indices: std.ArrayList(u32) = .empty;
        errdefer indices.deinit(gpa);

        var draws: [layout.drawn_count]Draw = undefined;
        for (&draws, 0..) |*draw, number| {
            const first = indices.items.len;
            switch (@as(Drawn, @fromBackingInt(@as(u32, @intCast(number))))) {
                .blades_near, .stalks, .leaves_near => try addStrips(gpa, &indices, layout.bunch, layout.pieces_near),
                .blades_far => try addStrips(gpa, &indices, layout.bunch, layout.pieces_far),
                .leaves_middle => try addDiamonds(gpa, &indices, layout.bunch),
                .leaves_far => try addDiamonds(gpa, &indices, layout.small_bunch),
                .sticks_round => try addTubes(gpa, &indices, layout.round_sticks, layout.round_sides),
                .sticks_thin => try addTubes(gpa, &indices, layout.thin_sticks, layout.thin_sides),
                .bodies_coarse => try indices.appendSlice(gpa, @ptrCast(plants.sphere.triangles(0))),
                .bodies_middle => try indices.appendSlice(gpa, @ptrCast(plants.sphere.triangles(1))),
                .stones_near => try addGrid(gpa, &indices, layout.stone_pieces_near),
                .stones_far => try addGrid(gpa, &indices, layout.stone_pieces_far),
                .bodies_fine => try indices.appendSlice(gpa, @ptrCast(plants.sphere.triangles(2))),
            }
            draw.* = .{ .indices = @intCast(indices.items.len - first), .first_index = @intCast(first) };
        }
        return .{ .indices = try indices.toOwnedSlice(gpa), .draws = draws };
    }

    pub fn free(self: Patterns, gpa: std.mem.Allocator) void {
        gpa.free(self.indices);
    }

    /// From one end of a leaf over its two sides to the other end.
    fn addDiamonds(gpa: std.mem.Allocator, out: *std.ArrayList(u32), count: u32) !void {
        for (0..count) |diamond| {
            const first: u32 = @intCast(diamond * 4);
            try out.appendSlice(gpa, &.{ first, first + 1, first + 2, first + 2, first + 1, first + 3 });
        }
    }

    /// Corners go left and right up the strip, and end with the point.
    fn addStrips(gpa: std.mem.Allocator, out: *std.ArrayList(u32), count: u32, pieces: u32) !void {
        for (0..count) |strip| for (0..pieces * 2 - 1) |number| {
            const corner: u32 = @intCast(strip * (pieces * 2 + 1) + number);
            const is_turned = number % 2 == 1;
            try out.appendSlice(gpa, &if (is_turned) .{ corner + 1, corner, corner + 2 } else .{ corner, corner + 1, corner + 2 });
        };
    }

    /// Squares of two triangles each, cut along the folds of an octahedron.
    fn addGrid(gpa: std.mem.Allocator, out: *std.ArrayList(u32), pieces: u32) !void {
        for (0..pieces) |row| for (0..pieces) |column| {
            const first: u32 = @intCast(row * (pieces + 1) + column);
            const right = first + 1;
            const below = first + pieces + 1;
            const last = below + 1;
            const falls = (row < pieces / 2) == (column < pieces / 2);
            try out.appendSlice(gpa, &if (falls) .{ first, below, right, right, below, last } else .{ first, below, last, first, last, right });
        };
    }

    /// Corners go around the lower end, and then around the upper one. The last of each lies on the first.
    fn addTubes(gpa: std.mem.Allocator, out: *std.ArrayList(u32), count: u32, sides: u32) !void {
        for (0..count) |tube| for (0..sides) |side| {
            const low: u32 = @intCast(tube * (sides + 1) * 2 + side);
            const high = low + sides + 1;
            try out.appendSlice(gpa, &.{ low, low + 1, high + 1, low, high + 1, high });
        };
    }
};
