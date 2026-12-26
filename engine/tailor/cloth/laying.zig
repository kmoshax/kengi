//! Lays a sheet on what is under it, where rays from outside meet that, and lets its beginning lie on what is worn already.
const std = @import("std");
const hot = @import("hot");
const bones = @import("../bones.zig");
const sheets = @import("sheet.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Holds = bones.Holds;
const Point = vectors.Point;
const Sheet = sheets.Sheet;
const Under = @import("under.zig").Under;
const V3 = vectors.V3;
const Way = @import("ways.zig").Way;
const all = vectors.all;
const blur = sheets.blur;
const float = vectors.float;
const kept = vectors.kept;
const smooth = vectors.smooth;

/// So many rows more are laid at both ends, for cloth that hangs over them.
pub const margin = 5;

/// Where a sheet begins and ends, in metres along its way.
pub const Size = struct {
    from: f64,
    to: f64,
    cell: f64,

    pub fn rows(self: Size) usize {
        return @as(usize, @intFromFloat(@round((self.to - self.from) / self.cell))) + 1;
    }

    pub fn begin(self: Size) f64 {
        return self.from - margin * self.cell;
    }
};

/// `spans` says for each row, with those of the margin, where it goes straight from one high place to the next, as a skirt does.
pub const lay = hot.function("tailor.laying.lay", layNow);

fn layNow(gpa: Allocator, way: *const Way, under: *const Under, size: *const Size, spans: []const bool) (Allocator.Error || error{NothingUnder})!Sheet {
    const look: Look = .{ .way = way, .under = under };
    const columns = @max(16, @as(usize, @intFromFloat(@round(look.widest(size) / size.cell))));

    const rings = try gpa.alloc(Ring, spans.len);
    for (rings, 0..) |*ring, row| ring.* = try look.ring(gpa, size.begin() + float(row) * size.cell, columns);

    const points = try gpa.alloc(Point, rings.len * columns);
    const holds = try gpa.alloc(Holds, points.len);
    const fars = try gpa.alloc(f64, columns);
    for (0..rings.len) |row| {
        // Past the end of a limb it goes on as it was.
        const ring = try nearestFull(rings, row);
        ring.fill(fars);
        if (spans[row]) try span(gpa, fars);

        const along = size.begin() + float(row) * size.cell;
        for (points[row * columns ..][0..columns], holds[row * columns ..][0..columns], fars, 0..) |*point, *hold, far, column| {
            point.* = kept(way.look(along, float(column) / float(columns)).at(far));
            hold.* = ring.holds(column);
        }
    }

    // Rays that just miss an edge must not leave a step.
    try blur(gpa, points, columns, 5);
    try blur(gpa, holds, columns, 6);
    return .init(gpa, way.*, size.begin(), size.cell, columns, points, holds);
}

fn nearestFull(rings: []const Ring, row: usize) !*const Ring {
    for (0..rings.len) |step| {
        if (step <= row and rings[row - step].isFull()) return &rings[row - step];
        if (row + step < rings.len and rings[row + step].isFull()) return &rings[row + step];
    }
    return error.NothingUnder;
}

/// Looks for what is under a sheet.
const Look = struct {
    way: *const Way,
    under: *const Under,

    const reach = 0.42;

    fn find(self: Look, along: f64, around: f64) ?Found {
        const look = self.way.look(along, around);
        const hit = self.under.hit(look.at(reach), -look.way, reach) orelse return null;
        return .{ .far = reach - hit.on.far, .holds = hit.holds() };
    }

    fn ring(self: Look, gpa: Allocator, along: f64, columns: usize) !Ring {
        const found = try gpa.alloc(?Found, columns);
        for (found, 0..) |*one, column| one.* = self.find(along, float(column) / float(columns));
        return .{ .found = found };
    }

    /// The length of the longest ring, about.
    fn widest(self: Look, size: *const Size) f64 {
        const rings = 12;
        const steps = 48;
        var most: f64 = 0;
        for (0..rings) |i| {
            const along = size.from + (size.to - size.from) * float(i) / (rings - 1);
            var places: [steps]V3 = undefined;
            var count: usize = 0;
            for (0..steps) |step| {
                const around = float(step) / steps;
                const found = self.find(along, around) orelse continue;
                places[count] = self.way.look(along, around).at(found.far);
                count += 1;
            }
            var long: f64 = 0;
            for (places[0..count], 0..) |place, k| long += vectors.distance(place, places[(k + 1) % count]);
            most = @max(most, long);
        }
        return most;
    }
};

const Found = struct { far: f64, holds: Holds };

/// What the rays of one row have found.
const Ring = struct {
    found: []const ?Found,

    fn isFull(self: Ring) bool {
        for (self.found) |one| if (one != null) return true;
        return false;
    }

    /// What holds the nearest place where there is something. Of two that are as near, each counts half.
    fn holds(self: Ring, column: usize) Holds {
        for (0..self.found.len) |step| {
            const one = self.found[self.before(column, step)] orelse self.found[self.behind(column, step)] orelse continue;
            const other = self.found[self.behind(column, step)] orelse one;
            return bones.mixed(&.{ &one.holds, &other.holds }, &.{ 0.5, 0.5 });
        }
        unreachable;
    }

    fn before(self: Ring, column: usize, steps: usize) usize {
        return (column + self.found.len - steps) % self.found.len;
    }

    fn behind(self: Ring, column: usize, steps: usize) usize {
        return (column + steps) % self.found.len;
    }

    /// Where a ray met nothing, a straight line goes from one side of the hole to the other.
    fn fill(self: Ring, fars: []f64) void {
        for (fars, 0..) |*far, column| {
            if (self.found[column]) |known| {
                far.* = known.far;
                continue;
            }
            var back: usize = 1;
            while (self.found[self.before(column, back)] == null) back += 1;
            var ahead: usize = 1;
            while (self.found[self.behind(column, ahead)] == null) ahead += 1;

            const line: Line = .{
                .first = self.found[self.before(column, back)].?.far,
                .last = self.found[self.behind(column, ahead)].?.far,
                .steps = back + ahead,
                .count = fars.len,
            };
            far.* = line.farAt(back);
        }
    }
};

/// Between two places of a ring that has `count` steps.
const Line = struct {
    first: f64,
    last: f64,
    steps: usize,
    count: usize,

    /// How far it is from the middle of the ring, seen in a direction between them.
    fn farAt(self: Line, step: usize) f64 {
        const whole = self.angle(self.steps);
        if (whole >= std.math.pi * 0.9) return self.first + (self.last - self.first) * float(step) / float(self.steps);
        return self.first * self.last * @sin(whole) /
            (self.first * @sin(self.angle(step)) + self.last * @sin(self.angle(self.steps - step)));
    }

    fn angle(self: Line, steps: usize) f64 {
        return float(steps) / float(self.count) * 2 * std.math.pi;
    }
};

/// Makes them the shortest line around everything.
fn span(gpa: Allocator, fars: []f64) !void {
    const count = fars.len;
    const old = try gpa.dupe(f64, fars);
    var start: usize = 0;
    for (old, 0..) |far, i| if (far > old[start]) {
        start = i;
    };

    var hull: std.ArrayList(usize) = .empty;
    for (start..start + count + 1) |i| {
        while (hull.items.len >= 2 and isDent(old, hull.items[hull.items.len - 2], hull.items[hull.items.len - 1], i)) _ = hull.pop();
        try hull.append(gpa, i);
    }

    for (hull.items[0 .. hull.items.len - 1], hull.items[1..]) |from, to| {
        const line: Line = .{ .first = old[from % count], .last = old[to % count], .steps = to - from, .count = count };
        for (from + 1..to) |i| fars[i % count] = @max(old[i % count], line.farAt(i - from));
    }
}

fn isDent(fars: []const f64, first: usize, second: usize, third: usize) bool {
    const a = flatPlace(fars, first);
    const u = flatPlace(fars, second) - a;
    const v = flatPlace(fars, third) - a;
    return u[0] * v[1] - u[1] * v[0] >= 0;
}

fn flatPlace(fars: []const f64, number: usize) vectors.V2 {
    const i = number % fars.len;
    const angle = float(i) / float(fars.len) * 2 * std.math.pi;
    return .{ @sin(angle) * fars[i], @cos(angle) * fars[i] };
}

/// What else a sheet lies on, up to so far along. From there on it hangs freely.
pub const Seam = struct { over: Under, until: f64 };

/// The same sheet, but its beginning lies on what is there already, as a sleeve that is sewn onto a coat.
pub const layOver = hot.function("tailor.laying.layOver", layOverNow);

fn layOverNow(gpa: Allocator, sheet: *const Sheet, seam: *const Seam) Allocator.Error!Sheet {
    // Whatever is deeper inside is seen by nobody.
    const deepest = 0.055;
    const thick = 0.0015;

    const is_inside = try gpa.alloc(bool, sheet.points.len);
    const depths = try gpa.alloc(f32, sheet.points.len);
    @memset(is_inside, false);
    @memset(depths, 0);
    for (depths, is_inside, 0..) |*depth, *inside, i| {
        if (sheet.alongOf(i / sheet.columns) >= seam.until) break;
        const at = sheet.point(i);
        const normal = sheet.normal(i);
        if (seam.over.hit(at + normal * all(deepest), -normal, deepest + thick)) |near| {
            inside.* = true;
            depth.* = @floatCast(deepest - near.on.far);
        } else {
            const far = 0.25;
            if (seam.over.hit(at + normal * all(far), -normal, far - deepest) != null) depth.* = deepest;
        }
    }

    // The line where it goes under must not follow every fold.
    const even = try gpa.dupe(f32, depths);
    try blur(gpa, even, sheet.columns, 8);
    const high = try gpa.alloc(f32, depths.len);
    for (high, depths, even, is_inside, 0..) |*lift, depth, evened, inside, i| {
        const fades = smooth(seam.until, seam.until * 0.6, sheet.alongOf(i / sheet.columns));
        lift.* = if (inside) @floatCast((depth + thick) * smooth(deepest * 0.9, deepest * 0.5, evened) * fades) else 0;
    }

    const lifts = try gpa.dupe(f32, high);
    try blur(gpa, lifts, sheet.columns, 3);
    const points = try gpa.alloc(Point, sheet.points.len);
    for (points, lifts, high, 0..) |*point, soft, least, i| {
        point.* = kept(sheet.point(i) + sheet.normal(i) * all(@max(soft, least)));
    }
    return sheet.with(gpa, points);
}
