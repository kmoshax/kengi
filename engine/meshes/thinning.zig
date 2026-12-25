//! Fewer triangles for whatever is seen from further away. A place is folded onto one beside it, the least important one first
//! (Garland and Heckbert, 1997), as far as the shape stays right in several poses (DeCoro and Rusinkiewicz, "Pose-independent
//! Simplification of Articulated Meshes", 2005). No place is made, so that bones and faces go on working.
const std = @import("std");
const math = @import("math");
const quadric = @import("quadric.zig");
const Quadric = quadric.Quadric;
const D3 = quadric.D3;
const V3 = math.V3;
const cross = quadric.cross;
const dot = quadric.dot;
const length = quadric.length;
const splat = quadric.splat;

pub const Mesh = struct {
    /// Where each point is, once for each pose.
    poses: []const []const V3,
    /// Where each point is on the pictures that are laid over it.
    places: []const [2]f32,
    /// Whatever else is mixed between the corners of a triangle and can be seen, such as colours.
    looks: []const [4]u8,
    triangles: []const Triangle,
    /// Whether a side may grow over a small edge beside it, though its picture does not go on there. This makes new points.
    sides_grow: bool = false,
};

/// Fewer and fewer triangles. Their points are those of the mesh, and after them the new ones.
pub const Thinned = struct {
    levels: []const []const Triangle,
    new: []const NewPoint,
};

/// It is where one point of the mesh is, and looks as another one.
pub const NewPoint = struct { place_of: u32, look_of: u32 };

/// Between triangles of different groups there is a border that can be seen.
pub const Triangle = struct { points: [3]u32, group: u32 };

/// Borders are thinner than what they are around, so that they count more than their size.
const border_weight = 4;
/// The least that a triangle still looks the same way as before a fold, and as in the file: the cosine of the angle.
const alike_after_fold = 0.3;
const alike_after_all = 0.1;

/// What is left for each of the `errors`, which rise: with nothing further than that from where it was, and without whatever is
/// smaller than twice as much. Everything is made with `arena`.
pub fn thinned(arena: std.mem.Allocator, gpa: std.mem.Allocator, mesh: Mesh, errors: []const f32) !Thinned {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var thinning: Thinning = try .init(scratch.allocator(), mesh);

    const levels = try arena.alloc([]const Triangle, errors.len);
    for (errors, levels) |most, *triangles| {
        try thinning.foldUpTo(most);
        try thinning.leaveOutSmaller(2 * most);
        triangles.* = try thinning.left(arena);
    }
    return .{ .levels = levels, .new = try arena.dupe(NewPoint, thinning.new.items) };
}

const nobody = std.math.maxInt(u32);

/// Points of a mesh lie on the same place when a seam of a picture goes through it.
const Place = struct {
    /// The first of the corners that are here.
    corner: u32 = nobody,
    /// How far, in metres, what is seen around it has been moved along the surface already.
    shifted: f64 = 0,
    /// Something around it is not the same any more since it was weighed.
    is_changed: bool = false,
    /// Whether there is a fold for it. A place without one may get one when something around it changes.
    has_fold: bool = false,
};

/// `from` goes onto `to`.
const Fold = struct {
    cost: f64,
    from: u32,
    to: u32,

    fn order(_: void, a: Fold, b: Fold) std.math.Order {
        const by_cost = std.math.order(a.cost, b.cost);
        return if (by_cost == .eq) std.math.order(a.from, b.from) else by_cost;
    }
};

const Thinning = struct {
    arena: std.mem.Allocator,
    mesh: Mesh,
    /// Three for each triangle: the point that each one has now.
    corners: []u32,
    is_left: []bool,
    /// The next corner at the same place.
    next: []u32,
    /// For all points, also the new ones.
    place_of: std.ArrayList(u32),
    /// Any point of the mesh at each place.
    point_of: []const u32,
    new: std.ArrayList(NewPoint) = .empty,
    places: []Place,
    /// For each pose, one for each place.
    quadrics: [][]Quadric,
    /// The best one for each place, as it was when the place was weighed. Almost all of them only get worse, so it is enough to weigh a
    /// place again when it is its turn.
    folds: std.PriorityQueue(Fold, void, Fold.order) = .empty,
    beside: std.ArrayList(u32) = .empty,

    fn init(arena: std.mem.Allocator, mesh: Mesh) !Thinning {
        const place_of, const point_of = try placesOf(arena, mesh.poses);
        const self: Thinning = .{
            .arena = arena,
            .mesh = mesh,
            .corners = try arena.alloc(u32, mesh.triangles.len * 3),
            .is_left = try arena.alloc(bool, mesh.triangles.len),
            .next = try arena.alloc(u32, mesh.triangles.len * 3),
            .place_of = .fromOwnedSlice(place_of),
            .point_of = point_of,
            .places = try arena.alloc(Place, point_of.len),
            .quadrics = try arena.alloc([]Quadric, mesh.poses.len),
        };
        @memset(self.places, .{});
        for (self.quadrics) |*list| {
            list.* = try arena.alloc(Quadric, point_of.len);
            @memset(list.*, .{});
        }

        var filled = self;
        for (mesh.triangles, 0..) |triangle, t| filled.addTriangle(triangle, @intCast(t));
        try filled.addBorders();
        for (0..filled.places.len) |place| try filled.weigh(@intCast(place));
        return filled;
    }

    fn addTriangle(self: *Thinning, triangle: Triangle, t: u32) void {
        self.corners[t * 3 ..][0..3].* = triangle.points;
        const around = self.placesAt(t);
        const a, const b, const c = around;
        self.is_left[t] = a != b and b != c and c != a;
        if (!self.is_left[t]) return;

        for (around, 0..) |place, k| {
            const corner: u32 = @intCast(t * 3 + k);
            self.next[corner] = self.places[place].corner;
            self.places[place].corner = corner;
        }
        for (self.quadrics, 0..) |list, pose| {
            const normal = self.normalOf(pose, around);
            const twice_area = length(normal);
            if (twice_area < 1e-14) continue;
            var plane: Quadric = .plane(normal / splat(twice_area), self.at(pose, a), twice_area);
            plane.area = twice_area;
            for (around) |place| list[place] = list[place].plus(plane);
        }
    }

    /// Where a group ends, a wall stands on its edge, so that the edge stays where it is.
    fn addBorders(self: *Thinning) !void {
        const Edge = struct { low: u32, high: u32, group: u32 };
        const Sides = struct { triangle: u32, count: u32 };
        var edges: std.AutoHashMapUnmanaged(Edge, Sides) = .empty;
        for (self.is_left, 0..) |is_left, t| {
            if (!is_left) continue;
            const around = self.placesAt(@intCast(t));
            for (around, 0..) |a, k| {
                const b = around[(k + 1) % 3];
                const edge: Edge = .{ .low = @min(a, b), .high = @max(a, b), .group = self.mesh.triangles[t].group };
                const known = try edges.getOrPutValue(self.arena, edge, .{ .triangle = @intCast(t), .count = 0 });
                known.value_ptr.count += 1;
            }
        }

        var each = edges.iterator();
        while (each.next()) |edge| {
            if (edge.value_ptr.count == 1) self.addWall(edge.key_ptr.low, edge.key_ptr.high, edge.value_ptr.triangle);
        }
    }

    fn addWall(self: *Thinning, from: u32, to: u32, triangle: u32) void {
        for (self.quadrics, 0..) |list, pose| {
            const foot = self.at(pose, from);
            const along = self.at(pose, to) - foot;
            const facing = cross(along, self.normalOf(pose, self.placesAt(triangle)));
            const size = length(facing);
            if (size < 1e-20) continue;

            const wall: Quadric = .plane(facing / splat(size), foot, dot(along, along) * border_weight);
            for ([_]u32{ from, to }) |place| list[place] = list[place].plus(wall);
        }
    }

    fn foldUpTo(self: *Thinning, most: f64) !void {
        while (true) {
            while (self.folds.peek()) |fold| {
                if (fold.cost > most) break;
                _ = self.folds.pop();
                if (self.places[fold.from].is_changed) try self.weigh(fold.from) else try self.apply(fold);
            }

            const known = self.folds.count();
            for (self.places, 0..) |place, p| {
                if (place.is_changed and !place.has_fold and place.corner != nobody) try self.weigh(@intCast(p));
            }
            if (self.folds.count() == known) return;
        }
    }

    fn apply(self: *Thinning, fold: Fold) !void {
        try self.markBeside(fold.from);
        const from = &self.places[fold.from];
        const to = &self.places[fold.to];
        for (self.quadrics) |list| list[fold.to] = list[fold.to].plus(list[fold.from]);
        to.shifted = @max(to.shifted, from.shifted + self.shift(fold.from, fold.to));

        var across = self.pointsAcross(fold.from, fold.to);
        for (across.pairs[0..across.count]) |*pair| {
            if (pair[1] == nobody) pair[1] = try self.newPoint(fold.to, pair[0]);
        }
        var corner = from.corner;
        while (corner != nobody) {
            const following = self.next[corner];
            if (self.touches(corner / 3, fold.to)) {
                self.takeAway(corner / 3, fold.from);
            } else {
                self.corners[corner] = across.get(self.corners[corner]).?;
                self.next[corner] = to.corner;
                to.corner = corner;
            }
            corner = following;
        }
        from.corner = nobody;
        try self.markBeside(fold.to);
    }

    fn markBeside(self: *Thinning, place: u32) !void {
        try self.findBeside(place);
        for (self.beside.items) |other| self.places[other].is_changed = true;
        self.places[place].is_changed = true;
    }

    /// Out of the lists of all its places but `except`, whose list somebody walks through right now.
    fn takeAway(self: *Thinning, triangle: u32, except: u32) void {
        for (self.placesAt(triangle), 0..) |place, k| {
            if (place == except) continue;
            const corner: u32 = @intCast(triangle * 3 + k);
            var link = &self.places[place].corner;
            while (link.* != corner) link = &self.next[link.*];
            link.* = self.next[corner];
        }
        self.is_left[triangle] = false;
    }

    /// Finds what this place can best be folded onto.
    fn weigh(self: *Thinning, from: u32) !void {
        const place = &self.places[from];
        place.is_changed = false;
        try self.findBeside(from);

        var best: ?Fold = null;
        for (self.beside.items) |to| {
            const known = if (best) |fold| fold.cost else std.math.inf(f64);
            const off = self.distance(from, to);
            if (off >= known or !self.isPossible(from, to)) continue;
            const cost = @max(off, place.shifted + self.shift(from, to));
            if (cost < known) best = .{ .cost = cost, .from = from, .to = to };
        }
        place.has_fold = best != null;
        if (best) |fold| try self.folds.push(self.arena, fold);
    }

    /// From the place where both come together to all surfaces that were around them, in the worst of the poses, in metres.
    fn distance(self: *const Thinning, from: u32, to: u32) f64 {
        var worst: f64 = 0;
        for (self.quadrics, 0..) |list, pose| worst = @max(worst, list[from].plus(list[to]).at(self.at(pose, to)));
        return @sqrt(worst);
    }

    /// How far a fold moves what is seen at `from` along the surface, in metres.
    fn shift(self: *const Thinning, from: u32, to: u32) f64 {
        const across = self.pointsAcross(from, to);
        var worst: f64 = 0;
        for (across.pairs[0..across.count]) |pair| {
            const point, const other = pair;
            if (other == nobody) {
                worst = @max(worst, length(self.at(0, to) - self.at(0, from)));
                continue;
            }
            var nearest: f64 = std.math.inf(f64);
            var seen: f64 = 0;
            var corner = self.places[from].corner;
            while (corner != nobody) : (corner = self.next[corner]) {
                if (self.corners[corner] != point or self.touches(corner / 3, to)) continue;
                var after: [3]u32 = self.corners[corner / 3 * 3 ..][0..3].*;
                after[corner % 3] = other;
                const cover = self.coverAt(point, after);
                if (cover.outside >= nearest) continue;
                nearest = cover.outside;
                seen = cover.shift;
            }
            worst = @max(worst, seen);
        }
        return worst;
    }

    const Cover = struct { outside: f64, shift: f64 };

    /// What a triangle shows at the place of a point that it covers from now on, and how far the point is outside of it.
    fn coverAt(self: *const Thinning, point: u32, triangle: [3]u32) Cover {
        const here = self.at(0, self.place_of.items[point]);
        const a, const b, const c = self.cornersOf(triangle);
        const normal = cross(b - a, c - a);
        const twice_area = length(normal);
        if (twice_area < 1e-14) return .{ .outside = std.math.inf(f64), .shift = 0 };

        const up = normal / splat(twice_area * twice_area);
        const shares: D3 = .{ dot(cross(b - here, c - here), up), dot(cross(c - here, a - here), up), dot(cross(a - here, b - here), up) };
        const on_picture = self.placeShift(point, triangle, shares, twice_area);
        const in_look = self.lookShift(point, triangle, shares) * length(a - here);
        const above = @abs(dot(normal, here - a)) / twice_area;
        return .{ .outside = -@reduce(.Min, shares), .shift = @max(on_picture, in_look, above) };
    }

    /// In metres, as large as the picture is on this triangle.
    fn placeShift(self: *const Thinning, point: u32, triangle: [3]u32, shares: D3, twice_area: f64) f64 {
        var places: [3]@Vector(2, f64) = undefined;
        var mixed: @Vector(2, f64) = @splat(0);
        for (&places, triangle, @as([3]f64, shares)) |*place, corner, share| {
            place.* = @floatCast(@as(@Vector(2, f32), self.mesh.places[self.lookOf(corner)]));
            mixed += place.* * @as(@Vector(2, f64), @splat(share));
        }
        const one = places[1] - places[0];
        const other = places[2] - places[0];
        const twice_area_on_picture = @abs(one[0] * other[1] - one[1] * other[0]);
        if (twice_area_on_picture < 1e-14) return 0;

        const away = mixed - @as(@Vector(2, f64), @floatCast(@as(@Vector(2, f32), self.mesh.places[self.lookOf(point)])));
        return @sqrt(@reduce(.Add, away * away) * twice_area / twice_area_on_picture);
    }

    /// From 0 to 1.
    fn lookShift(self: *const Thinning, point: u32, triangle: [3]u32, shares: D3) f64 {
        const Look = @Vector(4, f64);
        var mixed: Look = @splat(0);
        for (triangle, @as([3]f64, shares)) |corner, share| {
            mixed += @as(Look, @floatFromInt(@as(@Vector(4, u8), self.mesh.looks[self.lookOf(corner)]))) * @as(Look, @splat(share));
        }
        const should: Look = @floatFromInt(@as(@Vector(4, u8), self.mesh.looks[self.lookOf(point)]));
        return @min(1, @reduce(.Max, @abs(mixed - should)) / 255);
    }

    fn cornersOf(self: *const Thinning, triangle: [3]u32) [3]D3 {
        var out: [3]D3 = undefined;
        for (&out, triangle) |*corner, point| corner.* = self.at(0, self.place_of.items[point]);
        return out;
    }

    fn isPossible(self: *const Thinning, from: u32, to: u32) bool {
        return self.keepsSurfaces(from, to) and self.keepsSeams(from, to) and self.keepsSides(from, to);
    }

    /// Whatever lies beside both must be the third place of a triangle that goes away. Otherwise two surfaces would become one.
    fn keepsSurfaces(self: *const Thinning, from: u32, to: u32) bool {
        var corner = self.places[from].corner;
        while (corner != nobody) : (corner = self.next[corner]) {
            for (self.placesAt(corner / 3)) |place| {
                if (place == from or place == to) continue;
                if (self.isTriangle(place, to, to) and !self.isTriangle(from, to, place)) return false;
            }
        }
        return true;
    }

    /// Whether there is a triangle that touches all three.
    fn isTriangle(self: *const Thinning, a: u32, b: u32, c: u32) bool {
        var corner = self.places[a].corner;
        while (corner != nobody) : (corner = self.next[corner]) {
            if (self.touches(corner / 3, b) and self.touches(corner / 3, c)) return true;
        }
        return false;
    }

    /// Every point has an edge to a point of the other place, so that a seam is only folded along itself.
    fn keepsSeams(self: *const Thinning, from: u32, to: u32) bool {
        const across = self.pointsAcross(from, to);
        var corner = self.places[from].corner;
        while (corner != nobody) : (corner = self.next[corner]) if (across.get(self.corners[corner]) == null) return false;
        return true;
    }

    /// No triangle turns over in any pose, not even little by little.
    fn keepsSides(self: *const Thinning, from: u32, to: u32) bool {
        var corner = self.places[from].corner;
        while (corner != nobody) : (corner = self.next[corner]) {
            const before = self.placesAt(corner / 3);
            if (std.mem.indexOfScalar(u32, &before, to) != null) continue;
            const first = self.placesOfPoints(self.mesh.triangles[corner / 3].points);
            var after = before;
            after[corner % 3] = to;
            for (0..self.mesh.poses.len) |pose| {
                const new = self.normalOf(pose, after);
                if (length(new) < 1e-14) return false;
                if (!isAlike(self.normalOf(pose, before), new, alike_after_fold)) return false;
                if (!isAlike(self.normalOf(pose, first), new, alike_after_all)) return false;
            }
        }
        return true;
    }

    /// The points of one place, and the point of another place that each one has an edge to. Where sides grow, a point without one
    /// has `nobody`, and becomes a new point there.
    const Across = struct {
        pairs: [most][2]u32 = undefined,
        count: usize = 0,

        /// A place where more seams meet stays where it is.
        const most = 8;

        fn get(self: *const Across, point: u32) ?u32 {
            return for (self.pairs[0..self.count]) |pair| {
                if (pair[0] == point) break pair[1];
            } else null;
        }
    };

    fn pointsAcross(self: *const Thinning, from: u32, to: u32) Across {
        var across: Across = .{};
        var corner = self.places[from].corner;
        while (corner != nobody) : (corner = self.next[corner]) {
            const other = self.cornerAt(corner / 3, to) orelse continue;
            const point = self.corners[corner];
            if (across.get(point) != null or across.count == Across.most) continue;
            across.pairs[across.count] = .{ point, self.corners[other] };
            across.count += 1;
        }
        if (self.mesh.sides_grow) self.addGrowing(from, &across);
        return across;
    }

    fn addGrowing(self: *const Thinning, from: u32, across: *Across) void {
        var corner = self.places[from].corner;
        while (corner != nobody and across.count < Across.most) : (corner = self.next[corner]) {
            const point = self.corners[corner];
            if (across.get(point) != null) continue;
            across.pairs[across.count] = .{ point, nobody };
            across.count += 1;
        }
    }

    /// As `look` is, at another place.
    fn newPoint(self: *Thinning, place: u32, look: u32) !u32 {
        const wanted: NewPoint = .{ .place_of = self.point_of[place], .look_of = self.lookOf(look) };
        const first_new: u32 = @intCast(self.mesh.places.len);
        for (self.new.items, first_new..) |known, point| if (std.meta.eql(known, wanted)) return @intCast(point);

        try self.new.append(self.arena, wanted);
        try self.place_of.append(self.arena, place);
        return @intCast(self.place_of.items.len - 1);
    }

    fn lookOf(self: *const Thinning, point: u32) u32 {
        const first_new = self.mesh.places.len;
        return if (point < first_new) point else self.new.items[point - first_new].look_of;
    }

    fn cornerAt(self: *const Thinning, triangle: u32, place: u32) ?u32 {
        for (0..3) |k| {
            const corner: u32 = @intCast(triangle * 3 + k);
            if (self.place_of.items[self.corners[corner]] == place) return corner;
        }
        return null;
    }

    fn touches(self: *const Thinning, triangle: u32, place: u32) bool {
        return self.cornerAt(triangle, place) != null;
    }

    /// All places that share a triangle with this one.
    fn findBeside(self: *Thinning, place: u32) !void {
        self.beside.clearRetainingCapacity();
        var corner = self.places[place].corner;
        while (corner != nobody) : (corner = self.next[corner]) {
            for (self.placesAt(corner / 3)) |other| {
                if (other == place or std.mem.indexOfScalar(u32, self.beside.items, other) != null) continue;
                try self.beside.append(self.arena, other);
            }
        }
    }

    /// Whatever hangs together and fits into a box of this size goes away.
    fn leaveOutSmaller(self: *Thinning, size: f32) !void {
        const root = try self.arena.alloc(u32, self.places.len);
        for (root, 0..) |*own, place| own.* = @intCast(place);
        for (self.is_left, 0..) |is_left, t| {
            if (!is_left) continue;
            const a, const b, const c = self.placesAt(@intCast(t));
            root[rootOf(root, a)] = rootOf(root, b);
            root[rootOf(root, b)] = rootOf(root, c);
        }

        const Box = struct { low: D3 = @splat(std.math.inf(f64)), high: D3 = @splat(-std.math.inf(f64)) };
        const boxes = try self.arena.alloc(Box, self.places.len);
        @memset(boxes, .{});
        for (self.places, 0..) |place, p| {
            if (place.corner == nobody) continue;
            const box = &boxes[rootOf(root, @intCast(p))];
            box.low = @min(box.low, self.at(0, @intCast(p)));
            box.high = @max(box.high, self.at(0, @intCast(p)));
        }
        for (self.is_left, 0..) |is_left, t| {
            if (!is_left) continue;
            const box = boxes[rootOf(root, self.placesAt(@intCast(t))[0])];
            if (length(box.high - box.low) < size) self.takeAway(@intCast(t), nobody);
        }
    }

    fn rootOf(root: []u32, place: u32) u32 {
        var here = place;
        while (root[here] != here) {
            root[here] = root[root[here]];
            here = root[here];
        }
        return here;
    }

    fn left(self: *const Thinning, arena: std.mem.Allocator) ![]const Triangle {
        var out: std.ArrayList(Triangle) = .empty;
        for (self.is_left, self.mesh.triangles, 0..) |is_left, triangle, t| {
            if (is_left) try out.append(arena, .{ .points = self.corners[t * 3 ..][0..3].*, .group = triangle.group });
        }
        return out.items;
    }

    fn placesAt(self: *const Thinning, triangle: u32) [3]u32 {
        return self.placesOfPoints(self.corners[triangle * 3 ..][0..3].*);
    }

    fn placesOfPoints(self: *const Thinning, points: [3]u32) [3]u32 {
        var out: [3]u32 = undefined;
        for (&out, points) |*place, point| place.* = self.place_of.items[point];
        return out;
    }

    fn at(self: *const Thinning, pose: usize, place: u32) D3 {
        return @floatCast(self.mesh.poses[pose][self.point_of[place]]);
    }

    /// As long as twice the area.
    fn normalOf(self: *const Thinning, pose: usize, around: [3]u32) D3 {
        const a = self.at(pose, around[0]);
        return cross(self.at(pose, around[1]) - a, self.at(pose, around[2]) - a);
    }
};

fn isAlike(a: D3, b: D3, least: f64) bool {
    return dot(a, b) >= least * length(a) * length(b);
}

/// Gives the place of each point, and a point of each place. Two points share one when they are together in all poses.
fn placesOf(arena: std.mem.Allocator, poses: []const []const V3) !struct { []u32, []const u32 } {
    const sorted = try arena.alloc(u32, poses[0].len);
    for (sorted, 0..) |*point, i| point.* = @intCast(i);
    std.mem.sortUnstable(u32, sorted, poses, isBefore);

    const place_of = try arena.alloc(u32, sorted.len);
    var point_of: std.ArrayList(u32) = .empty;
    for (sorted, 0..) |point, i| {
        if (i == 0 or orderOf(poses, sorted[i - 1], point) != .eq) try point_of.append(arena, point);
        place_of[point] = @intCast(point_of.items.len - 1);
    }
    return .{ place_of, point_of.items };
}

fn isBefore(poses: []const []const V3, a: u32, b: u32) bool {
    return switch (orderOf(poses, a, b)) {
        .lt => true,
        .gt => false,
        .eq => a < b,
    };
}

/// Any order in which points at the same place come out equal. Even broken numbers have one this way.
fn orderOf(poses: []const []const V3, a: u32, b: u32) std.math.Order {
    for (poses) |points| {
        const one: [3]u32 = @bitCast(@as([3]f32, points[a] + math.splat(0)));
        const other: [3]u32 = @bitCast(@as([3]f32, points[b] + math.splat(0)));
        const order = std.mem.order(u32, &one, &other);
        if (order != .eq) return order;
    }
    return .eq;
}
