//! Triangles of one stuff that somebody wears.
const std = @import("std");
const bones = @import("../bones.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Holds = bones.Holds;
const Layer = @import("under.zig").Layer;
const Point = vectors.Point;
const Rays = @import("../rays.zig").Rays;
const Scan = @import("people").parts.Scan;
const Sheet = @import("sheet.zig").Sheet;
const Surface = @import("shaders").Surface;
const V2 = vectors.V2;
const V3 = vectors.V3;
const float = vectors.float;

/// What something is made of: a scanned material or a surface that the engine makes, in a colour as it looks on a screen.
pub const Stuff = struct { scan: ?Scan, surface: Surface, color: [3]f32 };

/// One point of a net. `on` is where it is on the cloth, in metres.
pub const Knot = struct { at: V3, on: V2, holds: *const Holds };

pub const Piece = struct {
    stuff: Stuff,
    points: std.ArrayList(V3) = .empty,
    normals: std.ArrayList(V3) = .empty,
    places: std.ArrayList(V2) = .empty,
    holds: std.ArrayList(Holds) = .empty,
    triangles: std.ArrayList([3]u32) = .empty,

    /// Points row by row. What is ahead of a row and what follows in it turn to the outside. In a closed one the last column is where the
    /// first one is.
    pub fn net(self: *Piece, gpa: Allocator, knots: []const Knot, columns: usize, is_closed: bool) !void {
        const whole: Net = .{ .knots = knots, .rows = knots.len / columns, .columns = columns, .is_closed = is_closed };
        const first: u32 = @intCast(self.points.items.len);
        for (knots, 0..) |knot, i| {
            try self.points.append(gpa, knot.at);
            try self.normals.append(gpa, whole.normalAt(i / columns, i % columns));
            try self.places.append(gpa, knot.on);
            try self.holds.append(gpa, knot.holds.*);
        }

        const wide: u32 = @intCast(columns);
        for (0..whole.rows - 1) |row| for (0..columns - 1) |column| {
            const a = first + @as(u32, @intCast(row * columns + column));
            try self.triangles.appendSlice(gpa, &.{ .{ a, a + wide, a + 1 }, .{ a + 1, a + wide, a + wide + 1 } });
        };
    }

    /// Becomes a whole sheet. Its ends are turned in so far.
    pub fn cover(self: *Piece, gpa: Allocator, sheet: *const Sheet, turned_in: f64) !void {
        const thick = 0.0025;
        const turned: usize = @intFromFloat(@round(turned_in / sheet.cell));
        const columns = sheet.columns + 1;

        const knots = try gpa.alloc(Knot, (sheet.rows + 2 * turned) * columns);
        for (knots, 0..) |*knot, i| {
            const on = float(i / columns) - float(turned);
            const last = float(sheet.rows - 1);
            const row = if (on < 0) -on else if (on > last) 2 * last - on else on;
            const index = sheet.at(@intFromFloat(row), @intCast(i % columns));
            const in: f64 = if (row == on) 0 else thick;
            knot.* = .{
                .at = sheet.point(index) - sheet.normal(index) * vectors.all(in),
                .on = .{ float(i % columns) * sheet.cell, -on * sheet.cell },
                .holds = &sheet.holds[index],
            };
        }
        try self.net(gpa, knots, columns, true);
    }
};

const Net = struct {
    knots: []const Knot,
    rows: usize,
    columns: usize,
    is_closed: bool,

    fn normalAt(self: Net, row: usize, column: usize) V3 {
        const down = self.at(@min(row + 1, self.rows - 1), column) - self.at(row -| 1, column);
        const aside = self.at(row, self.after(column)) - self.at(row, self.before(column));
        const across = vectors.cross(down, aside);
        return if (vectors.length(across) > 1e-14) vectors.unit(across) else vectors.up;
    }

    fn at(self: Net, row: usize, column: usize) V3 {
        return self.knots[row * self.columns + column].at;
    }

    fn after(self: Net, column: usize) usize {
        if (self.is_closed) return (column + 1) % (self.columns - 1);
        return @min(column + 1, self.columns - 1);
    }

    fn before(self: Net, column: usize) usize {
        if (self.is_closed) return (column + self.columns - 2) % (self.columns - 1);
        return column -| 1;
    }
};

/// The outside of clothes, all of them as one.
pub fn worn(gpa: Allocator, pieces: []const *const Piece) !Layer {
    var points: std.ArrayList(Point) = .empty;
    var triangles: std.ArrayList([3]u32) = .empty;
    var holds: std.ArrayList(Holds) = .empty;
    for (pieces) |piece| {
        const first: u32 = @intCast(points.items.len);
        for (piece.points.items) |point| try points.append(gpa, vectors.kept(point));
        for (piece.triangles.items) |triangle| try triangles.append(gpa, .{ first + triangle[0], first + triangle[1], first + triangle[2] });
        try holds.appendSlice(gpa, piece.holds.items);
    }
    return .{ .rays = try .init(gpa, points.items, triangles.items), .holds = holds.items };
}
