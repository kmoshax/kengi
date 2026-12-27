//! Cuts the triangles of a map into small groups that lie close together, so that each view draws only those that it sees.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const scene = @import("scene");
const Ball = @import("balls").Ball;
const Range = @import("cutting.zig").Range;
const Way = @import("cutting.zig").Way;
const Kinds = @import("kinds.zig").Kinds;
const material_bits = @import("map").layout.material_bits;
const V3 = math.V3;
const Thing = shaders.Thing;

/// Triangles in one group, at most.
const most = 128;

const Triangle = struct { corners: [3]u32, middle: V3 };

/// Which things of something are drawn in each way.
const Ranges = std.EnumArray(Way, Range);

/// A cell of a large map, as it is seen from near and from far away.
pub const Tile = struct { low: V3, high: V3, near: Ranges, far: Ranges };

/// Copies that stand close together, in one level. Some of them are drawn where a pixel shows between `finest` and `coarsest` metres.
pub const Bunch = struct { tile: u32, way: Way, ball: Ball, finest: f32, coarsest: f32, things: Range };

/// Metres along each side of the square that a bunch stands on.
const bunch_size = 25;

pub const Clusters = struct {
    /// The corners of all triangles: those of the kinds, then one group after the other.
    indices: []const u32,
    /// One for each group, and for each copy one for every portion of its kind.
    things: []const Thing,
    /// Those that are drawn in the same way follow each other. Without what is in the tiles and bunches.
    ranges: Ranges,
    tiles: []const Tile,
    bunches: []const Bunch,

    /// `ways` says it for each material. The result lives in `arena`.
    pub fn cut(arena: std.mem.Allocator, map: scene.Map, ways: []const Way, kinds: Kinds) !Clusters {
        var cutter: Cutter = .{ .arena = arena, .map = map, .kinds = kinds, .ways = ways };
        try cutter.indices.appendSlice(arena, kinds.indices);
        const cells = map.list(.cells);
        const ranges = if (cells.len == 0) try cutter.cutWhole() else try cutter.cutAround(cells);

        const tiles = try arena.alloc(Tile, cells.len);
        for (cells, tiles, 0..) |cell, *tile, number| {
            tile.* = .{ .low = cell.low, .high = cell.high, .near = try cutter.cutSpan(cell.near), .far = try cutter.cutSpan(cell.far) };
            try cutter.addBunches(cell.copies, @intCast(number));
        }
        return .{
            .indices = cutter.indices.items,
            .things = cutter.things.items,
            .ranges = ranges,
            .tiles = tiles,
            .bunches = cutter.bunches.items,
        };
    }
};

const Cutter = struct {
    arena: std.mem.Allocator,
    map: scene.Map,
    kinds: Kinds,
    ways: []const Way,
    indices: std.ArrayList(u32) = .empty,
    things: std.ArrayList(Thing) = .empty,
    bunches: std.ArrayList(Bunch) = .empty,

    /// Of a map that is always drawn as a whole.
    fn cutWhole(self: *Cutter) !Ranges {
        var ranges: Ranges = .initFill(.{});
        for (std.enums.values(Way)) |way| {
            const first = self.things.items.len;
            for (scene.ownParts(self.map)) |part| try self.cutPart(part, way);
            for (self.map.list(.copies), 1..) |copy, number| {
                for (self.kinds.all[copy.kind]) |portion| if (self.ways[portion.material] == way) try self.addCopy(copy, number, portion);
            }
            ranges.set(way, self.since(first));
        }
        return ranges;
    }

    /// Only what is in none of the cells.
    fn cutAround(self: *Cutter, cells: []const scene.Cell) !Ranges {
        const parts = scene.ownParts(self.map);
        var is_in_cell: std.DynamicBitSetUnmanaged = try .initEmpty(self.arena, parts.len);
        for (cells) |cell| {
            for ([_]scene.Span{ cell.near, cell.far }) |span| is_in_cell.setRangeValue(.{ .start = span.first, .end = span.first + span.count }, true);
        }

        var ranges: Ranges = .initFill(.{});
        for (std.enums.values(Way)) |way| {
            const first = self.things.items.len;
            for (parts, 0..) |part, number| if (!is_in_cell.isSet(number)) try self.cutPart(part, way);
            ranges.set(way, self.since(first));
        }
        return ranges;
    }

    fn cutSpan(self: *Cutter, span: scene.Span) !Ranges {
        var ranges: Ranges = .initFill(.{});
        for (std.enums.values(Way)) |way| {
            const first = self.things.items.len;
            for (scene.ownParts(self.map)[span.first..][0..span.count]) |part| try self.cutPart(part, way);
            ranges.set(way, self.since(first));
        }
        return ranges;
    }

    fn since(self: *const Cutter, first: usize) Range {
        return .{ .first = @intCast(first), .count = @intCast(self.things.items.len - first) };
    }

    fn cutPart(self: *Cutter, part: scene.Part, way: Way) !void {
        if (self.ways[part.material] != way) return;
        try self.divide(try self.trianglesOf(self.map.list(.indices)[part.first..][0 .. part.count / 3 * 3]), part.material);
    }

    /// Copies are counted from 1, because the map itself is the first one.
    fn addCopy(self: *Cutter, copy: scene.Copy, number: usize, portion: Kinds.Portion) !void {
        const size = math.length(@as(V3, copy.right));
        try self.things.append(self.arena, .{
            .middle = Kinds.placed(copy, portion.ball.middle),
            .radius = size * portion.ball.radius,
            .finest = size * portion.finest,
            .coarsest = size * portion.coarsest,
            .first = portion.first,
            .count = portion.count,
            .number = @as(u32, @intCast(number)) << material_bits | portion.material,
        });
    }

    fn addBunches(self: *Cutter, span: scene.Span, tile: u32) !void {
        const copies = self.map.list(.copies);
        const numbers = try self.arena.alloc(u32, span.count);
        for (numbers, span.first..) |*number, copy| number.* = @intCast(copy);
        std.mem.sortUnstable(u32, numbers, copies, standsBefore);

        var first: usize = 0;
        while (first < numbers.len) {
            const square = squareOf(copies[numbers[first]]);
            var end = first + 1;
            while (end < numbers.len and std.mem.eql(i32, &squareOf(copies[numbers[end]]), &square)) end += 1;
            for (std.enums.values(Way)) |way| for (0..Kinds.levels) |level| try self.addBunch(numbers[first..end], tile, way, level);
            first = end;
        }
    }

    fn addBunch(self: *Cutter, numbers: []const u32, tile: u32, way: Way, level: usize) !void {
        const first = self.things.items.len;
        for (numbers) |number| {
            const copy = self.map.list(.copies)[number];
            for (self.kinds.all[copy.kind]) |portion| {
                if (portion.level == level and self.ways[portion.material] == way) try self.addCopy(copy, number + 1, portion);
            }
        }
        const things = self.things.items[first..];
        if (things.len == 0) return;

        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        var finest = std.math.inf(f32);
        var coarsest: f32 = 0;
        for (things) |thing| {
            low = @min(low, @as(V3, thing.middle) - math.splat(thing.radius));
            high = @max(high, @as(V3, thing.middle) + math.splat(thing.radius));
            finest = @min(finest, thing.finest);
            coarsest = @max(coarsest, thing.coarsest);
        }
        try self.bunches.append(self.arena, .{
            .tile = tile,
            .way = way,
            .ball = .{ .middle = (low + high) * math.splat(0.5), .radius = math.length(high - low) * 0.5 },
            .finest = finest,
            .coarsest = coarsest,
            .things = self.since(first),
        });
    }

    fn squareOf(copy: scene.Copy) [2]i32 {
        return .{ @intFromFloat(@floor(copy.position[0] / bunch_size)), @intFromFloat(@floor(copy.position[2] / bunch_size)) };
    }

    fn standsBefore(copies: []const scene.Copy, a: u32, b: u32) bool {
        const one = squareOf(copies[a]);
        const other = squareOf(copies[b]);
        return if (one[0] != other[0]) one[0] < other[0] else if (one[1] != other[1]) one[1] < other[1] else a < b;
    }

    fn trianglesOf(self: *Cutter, indices: []const u32) ![]Triangle {
        const triangles = try self.arena.alloc(Triangle, indices.len / 3);
        for (triangles, 0..) |*triangle, i| {
            const corners = indices[i * 3 ..][0..3].*;
            var sum: V3 = @splat(0);
            for (corners) |corner| sum += self.map.list(.vertices)[corner].position;
            triangle.* = .{ .corners = corners, .middle = sum / math.splat(3) };
        }
        return triangles;
    }

    /// Halves them where they reach farthest, until each group is small enough. All groups but one are full.
    fn divide(self: *Cutter, triangles: []Triangle, material: u32) !void {
        if (triangles.len == 0) return;
        if (triangles.len <= most) return self.finish(triangles, material);

        var low = triangles[0].middle;
        var high = low;
        for (triangles) |triangle| {
            low = @min(low, triangle.middle);
            high = @max(high, triangle.middle);
        }
        const size: [3]f32 = high - low;
        const axis = std.mem.indexOfMax(f32, &size);
        std.mem.sortUnstable(Triangle, triangles, axis, isBefore);

        const groups = std.math.divCeil(usize, triangles.len, most) catch unreachable;
        const half = groups / 2 * most;
        try self.divide(triangles[0..half], material);
        try self.divide(triangles[half..], material);
    }

    fn isBefore(axis: usize, a: Triangle, b: Triangle) bool {
        return @as([3]f32, a.middle)[axis] < @as([3]f32, b.middle)[axis];
    }

    fn finish(self: *Cutter, triangles: []const Triangle, material: u32) !void {
        const first = self.indices.items.len;
        for (triangles) |triangle| try self.indices.appendSlice(self.arena, &triangle.corners);
        const ball: Ball = .around(self.map.list(.vertices), self.indices.items[first..]);
        try self.things.append(self.arena, .{
            .middle = ball.middle,
            .radius = ball.radius,
            .coarsest = 2 * ball.radius,
            .first = @intCast(first),
            .count = @intCast(self.indices.items.len - first),
            .number = material,
        });
    }
};
