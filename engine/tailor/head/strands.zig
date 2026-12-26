//! Single hairs that grow out of the skin. Each is bound to the skin at its root, so that it goes wherever the face takes it.
const std = @import("std");
const obj = @import("../scans/obj.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Corner = obj.Corner;
const Dice = @import("../dice.zig").Dice;
const Marks = @import("regions.zig").Marks;
const Place = vectors.Place;
const Point = vectors.Point;
const Rays = @import("../rays.zig").Rays;
const V2 = vectors.V2;
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const dot = vectors.dot;
const smooth = vectors.smooth;
const unit = vectors.unit;

pub const Strand = struct {
    /// From the root to the tip.
    points: [most]V3,
    /// Where each of them goes along with the skin.
    bound: [most]Bound,
    count: usize,
    width: f64,
    /// Tells it apart from its neighbours.
    random: f64,
    /// Lashes are darker than the hair of a head.
    darkness: f64,

    const most = 5;
};

/// A place on a triangle of the skin, as much of each corner as its share says.
pub const Bound = struct {
    corners: [3]u32,
    shares: [3]f64,

    pub fn on(self: Bound, points: []const Point) V3 {
        var places: [3]V3 = undefined;
        for (&places, self.corners) |*place, corner| place.* = vectors.from(points[corner]);
        return vectors.blend(places, self.shares);
    }
};

/// Skin that hair grows on.
pub const Ground = struct {
    points: []const Point,
    skin: *const Rays,

    const Spot = struct { root: V3, normal: V3, bound: Bound };

    fn facing(self: Ground, triangle: usize) V3 {
        return unit(self.skin.facing(@intCast(triangle)));
    }

    fn middle(self: Ground, triangle: usize) V3 {
        var places: [3]V3 = undefined;
        for (&places, self.skin.corners[triangle]) |*place, corner| place.* = vectors.from(self.points[corner]);
        return vectors.middle(&places);
    }
};

/// From the nose to the temple.
const brows = [2][5]usize{ .{ 21, 20, 19, 18, 17 }, .{ 22, 23, 24, 25, 26 } };

pub fn growBrows(gpa: Allocator, strands: *std.ArrayList(Strand), marks: *const Marks, ground: Ground) !void {
    const for_each = 420;
    var dice: Dice = .{ .state = 7 };
    for (brows) |brow| {
        var line: [brow.len]V3 = undefined;
        for (&line, brow) |*place, mark| place.* = marks.at[mark];
        for (0..for_each) |_| try strands.append(gpa, browHair(&line, ground, &dice) orelse continue);
    }
}

fn browHair(line: []const V3, ground: Ground, dice: *Dice) ?Strand {
    const along = dice.roll();
    const height = dice.roll() + dice.roll() - 1;
    const thick = 0.0048 * smooth(-0.15, 0.2, along) * (1 - 0.62 * smooth(0.45, 1, along));
    const outward = unit(onLine(line, @min(along + 0.05, 1.05)) - onLine(line, along - 0.05));

    const from = onLine(line, along) + V3{ 0, height * thick, 0.03 };
    const hit = ground.skin.hit(from, .{ 0, 0, -1 }, 0.08) orelse return null;
    const normal = ground.facing(hit.triangle);
    const root = from - V3{ 0, 0, hit.far };
    const up = unit(vectors.up - normal * all(normal[1]));

    // At the nose they stand up, and further on they lie down along the brow, from both sides toward its middle.
    const lies = smooth(0, 0.4, along);
    const rises = 1 - lies * 0.8 - height * 0.45 * lies + (dice.roll() - 0.5) * 0.3;
    const way = unit(outward * all(0.25 + lies) + up * all(rises));
    const long = (0.0055 + 0.0035 * dice.roll()) * (1 - 0.3 * smooth(0.7, 1, along));

    const bound: Bound = .{ .corners = ground.skin.corners[hit.triangle], .shares = .{ 1 - hit.second - hit.third, hit.second, hit.third } };
    var strand: Strand = .{
        .points = undefined,
        .bound = @splat(bound),
        .count = 4,
        .width = 0.00011,
        .random = dice.roll(),
        .darkness = 0.75,
    };
    for (strand.points[0..4], [4]f64{ 0, 0.33, 0.67, 1 }) |*point, part| {
        const far = part * long;
        const lift = 0.0009 * @sin(part * std.math.pi * 0.75) + 0.0001;
        point.* = root + (way * all(far) + normal * all(lift - 2.2 * (far * far)));
    }
    return strand;
}

/// `part` is from 0 to 1, and a little beyond on both sides.
fn onLine(line: []const V3, part: f64) V3 {
    const at = part * vectors.float(line.len - 1);
    const first: usize = @intFromFloat(std.math.clamp(@floor(at), 0, vectors.float(line.len - 2)));
    const rest = at - vectors.float(first);
    return line[first] * all(1 - rest) + line[first + 1] * all(rest);
}

/// Hair as whoever makes a person describes it.
pub const Hair = struct {
    strands: usize,
    shortest: f64,
    longest: f64,
    width: f64,
    /// Which way it lies, and how far single hairs go another way.
    combed: V3,
    scatter: V3,
    /// How far it stands off the skin.
    lift: f64,
    darkness: f64,
    /// How dark the skin between it is.
    shade: f64,

    fn way(self: Hair, normal: V3, dice: *Dice) V3 {
        var goes: [3]f64 = self.combed;
        for (&goes, @as([3]f64, self.scatter)) |*value, far| if (far > 0) {
            value.* += (dice.roll() - 0.5) * far;
        };
        return unit(goes - normal * all(dot(goes, normal)));
    }
};

/// `thickness` has a function `at(V3) f64` that says how thick hair grows somewhere, from 0 to 1. Nothing grows under what is worn.
pub fn growHair(gpa: Allocator, strands: *std.ArrayList(Strand), hair: Hair, ground: Ground, worn: anytype, thickness: anytype) !void {
    var triangles: std.ArrayList(u32) = .empty;
    var sizes: std.ArrayList(f64) = .empty;
    var size: f64 = 0;
    for (0..ground.skin.corners.len) |triangle| {
        const middle = ground.middle(triangle);
        if (!(thickness.at(middle) > 0) or worn.covers(middle, ground.facing(triangle))) continue;
        size += vectors.length(ground.skin.facing(@intCast(triangle)));
        try triangles.append(gpa, @intCast(triangle));
        try sizes.append(gpa, size);
    }
    if (triangles.items.len == 0) return;

    var dice: Dice = .{ .state = 5 };
    for (0..hair.strands) |_| {
        const place = std.sort.lowerBound(f64, sizes.items, dice.roll() * size, orderOf);
        const triangle = triangles.items[@min(place, triangles.items.len - 1)];
        const first = @sqrt(dice.roll());
        const second = dice.roll();
        const bound: Bound = .{
            .corners = ground.skin.corners[triangle],
            .shares = .{ 1 - first, first * (1 - second), first * second },
        };
        const root = bound.on(ground.points);
        // Toward its edge it gets thinner.
        if (dice.roll() > thickness.at(root)) continue;

        const normal = ground.facing(triangle);
        const way = hair.way(normal, &dice);
        const long = hair.shortest + (hair.longest - hair.shortest) * dice.roll();
        var strand: Strand = .{
            .points = undefined,
            .bound = @splat(bound),
            .count = 3,
            .width = hair.width,
            .random = dice.roll(),
            .darkness = hair.darkness,
        };
        for (strand.points[0..3], [3]f64{ 0, 0.5, 1 }) |*point, part| {
            point.* = root + (way * all(part * long) + normal * all(0.0003 + hair.lift * @sin(part * 2)));
        }
        try strands.append(gpa, strand);
    }
}

fn orderOf(goal: f64, size: f64) std.math.Order {
    return std.math.order(goal, size);
}

/// Along strips that show where lashes go: across a strip is along the lid, and up a strip is from the root to the tip.
pub fn growLashes(gpa: Allocator, strands: *std.ArrayList(Strand), polygons: *obj.Polygons.Range, places: []const Place, points: []const Point, eyes: [2]V3) !void {
    var dice: Dice = .{ .state = 11 };
    for (try stripsOf(gpa, polygons)) |polygons_of_strip| {
        const strip: Strip = .init(polygons_of_strip, places, points, eyes);
        const count: usize = if (strip.is_upper) 46 else 30;
        for (0..count) |_| try strands.append(gpa, strip.lash(&dice) orelse continue);
    }
}

const Strip = struct {
    polygons: []const []const Corner,
    places: []const Place,
    points: []const Point,
    low: V2,
    high: V2,
    root_is_low: bool,
    is_upper: bool,

    fn init(polygons: []const []const Corner, places: []const Place, points: []const Point, eyes: [2]V3) Strip {
        var self: Strip = .{
            .polygons = polygons,
            .places = places,
            .points = points,
            .low = @splat(std.math.inf(f64)),
            .high = @splat(-std.math.inf(f64)),
            .root_is_low = undefined,
            .is_upper = undefined,
        };
        for (polygons) |polygon| for (polygon) |corner| {
            self.low = @min(self.low, self.placeOf(corner));
            self.high = @max(self.high, self.placeOf(corner));
        };

        const everywhere = std.math.inf(f64);
        self.root_is_low = toEye(self.middle(self.low[1], 1e-4), eyes) < toEye(self.middle(self.high[1], 1e-4), eyes);
        self.is_upper = self.middle(0, everywhere)[1] > @min(eyes[0][1], eyes[1][1]);
        return self;
    }

    fn placeOf(self: *const Strip, corner: Corner) V2 {
        return @as(@Vector(2, f32), self.places[corner.place]);
    }

    /// Of all corners whose place on the picture is so near to this height.
    fn middle(self: *const Strip, height: f64, near: f64) V3 {
        var sum = all(0);
        var count: f64 = 0;
        for (self.polygons) |polygon| for (polygon) |corner| {
            if (@abs(self.placeOf(corner)[1] - height) >= near) continue;
            sum += vectors.from(self.points[corner.point]);
            count += 1;
        };
        return sum / all(count);
    }

    fn toEye(place: V3, eyes: [2]V3) f64 {
        return @min(vectors.distance(eyes[0], place), vectors.distance(eyes[1], place));
    }

    fn lash(self: *const Strip, dice: *Dice) ?Strand {
        const across = self.low[0] + (self.high[0] - self.low[0]) * (0.01 + 0.98 * dice.roll());
        const long = 0.65 + 0.35 * dice.roll();
        const lean = (dice.roll() - 0.5) * 0.03;

        var strand: Strand = .{
            .points = undefined,
            .bound = undefined,
            .count = 5,
            .width = if (self.is_upper) 0.00013 else 0.00009,
            .random = undefined,
            .darkness = 1,
        };
        for (&strand.points, &strand.bound, [5]f64{ 0, 0.25, 0.5, 0.75, 1 }) |*point, *bound, part| {
            const up = if (self.root_is_low) part * long else 1 - part * long;
            const height = self.low[1] + (self.high[1] - self.low[1]) * (0.001 + 0.998 * up);
            bound.* = self.boundAt(.{ across + lean * part * part, height }) orelse return null;
            point.* = bound.on(self.points);
        }
        strand.random = dice.roll();
        return strand;
    }

    /// The three points around a place on the pictures, and how much each counts there.
    fn boundAt(self: *const Strip, on: V2) ?Bound {
        const little = 1e-6;
        for (self.polygons) |polygon| for (polygon[1 .. polygon.len - 1], polygon[2..]) |next, last| {
            const a = self.placeOf(polygon[0]);
            const u = self.placeOf(next) - a;
            const v = self.placeOf(last) - a;
            const to = on - a;
            const size = u[0] * v[1] - v[0] * u[1];
            const second = (to[0] * v[1] - v[0] * to[1]) / size;
            const third = (u[0] * to[1] - to[0] * u[1]) / size;
            if (second >= -little and third >= -little and second + third <= 1 + little) {
                return .{ .corners = .{ polygon[0].point, next.point, last.point }, .shares = .{ 1 - second - third, second, third } };
            }
        };
        return null;
    }
};

/// Polygons that share points belong to one strip.
fn stripsOf(gpa: Allocator, polygons: *obj.Polygons.Range) ![]const []const []const Corner {
    var strips: std.ArrayList(std.ArrayList([]const Corner)) = .empty;
    var strip_of: std.AutoHashMapUnmanaged(u32, usize) = .empty;
    while (polygons.take()) |polygon| {
        var strip = strips.items.len;
        for (polygon) |corner| strip = @min(strip, strip_of.get(corner.point) orelse strip);
        if (strip == strips.items.len) try strips.append(gpa, .empty);

        // Two strips that this one joins were only parts of one.
        for (polygon) |corner| {
            const other = strip_of.get(corner.point) orelse continue;
            if (other == strip) continue;
            for (strips.items[other].items) |moved| for (moved) |known| try strip_of.put(gpa, known.point, strip);
            try strips.items[strip].appendSlice(gpa, strips.items[other].items);
            strips.items[other].clearRetainingCapacity();
        }
        try strips.items[strip].append(gpa, polygon);
        for (polygon) |corner| try strip_of.put(gpa, corner.point, strip);
    }

    var whole: std.ArrayList([]const []const Corner) = .empty;
    for (strips.items) |strip| if (strip.items.len > 0) try whole.append(gpa, strip.items);
    return whole.items;
}
