//! What a thing is made of while it is described: corners and triangles for each look. Sides that nearly go on in the same way are shaded
//! as one round side.
const std = @import("std");
const core = @import("core");
const Look = @import("look.zig").Look;
const vectors = @import("vectors.zig");
const V2 = vectors.V2;
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const dot = vectors.dot;
const length = vectors.length;
const unit = vectors.unit;

pub fn beginThing(seed: i64) Thing {
    const draft = core.memory.create(Draft) catch @panic("OOM");
    draft.* = .{ .gpa = core.memory.*, .dice = @as(u32, @truncate(@as(u64, @bitCast(seed)))) *% 0x9e3779b1 };
    return .{ .draft = draft };
}

pub const Thing = struct {
    draft: *Draft,

    pub fn chance(self: Thing) f64 {
        return self.draft.chance();
    }

    pub fn board(self: Thing, size: V3, frame: anytype, material: anytype, bevel: f64, dye: f64, taper: f64, lies: bool) void {
        const cut: Board = .{ .half = size / all(2), .bevel = bevel, .taper = taper, .lies = lies };
        self.draft.board(cut, .of(frame), .of(material), dye);
    }

    pub fn sheet(self: Thing, lines: core.List(core.List(V3)), across: core.List(f64), along: core.List(f64), material: anytype, dye: f64) void {
        var made = self.draft.begin();
        defer made.end();
        const own = made.scratch([]const V3, lines.items.len);
        for (own, lines.items) |*places, line| places.* = line.items;
        made.sheet(own, across.items, along.items, dye);
        made.add(.of(material));
    }

    pub fn turned(self: Thing, outline: core.List(V2), frame: anytype, material: anytype, sides: i64, dye: f64) void {
        self.draft.turned(outline.items, .of(frame), .of(material), @intCast(sides), dye);
    }

    pub fn disc(self: Thing, radius: f64, frame: anytype, material: anytype, sides: i64, dye: f64) void {
        self.draft.disc(radius, .of(frame), .of(material), @intCast(sides), dye);
    }

    pub fn rod(self: Thing, places: core.List(V3), radius: f64, material: anytype, sides: i64) void {
        self.draft.rod(places.items, radius, .of(material), @intCast(sides));
    }

    pub fn add(self: Thing, faces: anytype, material: anytype) void {
        var made = self.draft.begin();
        defer made.end();
        for (faces.items) |face| made.face(face.places.items, face.picture.items, face.dye);
        made.add(.of(material));
    }

    pub fn darken(self: Thing, share: anytype) void {
        for (self.draft.parts.items) |part| {
            for (part.corners.items) |*corner| corner.dye *= share.run(.{corner.place});
        }
    }

    pub fn take(self: Thing, other: Thing, frame: anytype) void {
        self.draft.take(other.draft, .of(frame));
    }

    pub fn move(self: Thing, by: V3) void {
        for (self.draft.parts.items) |part| {
            for (part.corners.items) |*corner| corner.place += by;
        }
    }
};

pub const Frame = struct {
    at: V3,
    right: V3,
    above: V3,
    ahead: V3,

    pub fn of(frame: anytype) Frame {
        return .{ .at = frame.at, .right = frame.right, .above = frame.above, .ahead = frame.ahead };
    }

    fn place(self: Frame, away: V3) V3 {
        return self.at + self.way(away);
    }

    fn way(self: Frame, away: V3) V3 {
        return self.right * all(away[0]) + self.above * all(away[1]) + self.ahead * all(away[2]);
    }
};

pub const Corner = struct { place: V3, out: V3, uv: V2, dye: f64 };

/// Whatever of a thing has the same look.
pub const Part = struct {
    look: Look,
    corners: std.ArrayList(Corner) = .empty,
    indices: std.ArrayList(u32) = .empty,
    known: std.AutoHashMapUnmanaged(Name, u32) = .empty,

    /// Corners with the same name are one.
    const Name = struct { place: [3]i64, out: [3]i64, uv: [2]i64, dye: i64 };

    fn number(self: *Part, gpa: std.mem.Allocator, corner: Corner) u32 {
        const name: Name = .{
            .place = nameOf(corner.place),
            .out = nameOf(corner.out),
            .uv = .{ rounded(corner.uv[0] * 1e4), rounded(corner.uv[1] * 1e4) },
            .dye = rounded(corner.dye * 1e3),
        };
        const entry = self.known.getOrPut(gpa, name) catch @panic("OOM");
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(self.corners.items.len);
            self.corners.append(gpa, corner) catch @panic("OOM");
        }
        return entry.value_ptr.*;
    }
};

const Board = struct {
    half: V3,
    bevel: f64,
    taper: f64,
    lies: bool,

    fn tapered(self: Board, place: V3) V3 {
        const by = 1 + (self.taper - 1) * (0.5 + place[2] / (2 * self.half[2]));
        return .{ place[0] * by, place[1] * by, place[2] };
    }
};

pub const Draft = struct {
    gpa: std.mem.Allocator,
    parts: std.ArrayList(Part) = .empty,
    dice: u32,

    /// Tommy Ettinger's mulberry32.
    fn chance(self: *Draft) f64 {
        self.dice +%= 0x6d2b79f5;
        var mixed = (self.dice ^ (self.dice >> 15)) *% (self.dice | 1);
        mixed ^= mixed +% (mixed ^ (mixed >> 7)) *% (mixed | 61);
        return @as(f64, @floatFromInt(mixed ^ (mixed >> 14))) / (1 << 32);
    }

    /// Somewhere in the picture of the material, so that no two boards show the same of it.
    fn anywhere(self: *Draft) V2 {
        const across = self.chance() * 5;
        return .{ across, self.chance() * 5 };
    }

    fn partOf(self: *Draft, look: Look) *Part {
        for (self.parts.items) |*part| if (std.meta.eql(part.look, look)) return part;
        self.parts.append(self.gpa, .{ .look = look }) catch @panic("OOM");
        return &self.parts.items[self.parts.items.len - 1];
    }

    fn begin(self: *Draft) Faces {
        return .{ .draft = self, .memory = .init(self.gpa) };
    }

    fn board(self: *Draft, form: Board, frame: Frame, look: Look, dye: f64) void {
        const moved = self.anywhere();
        var made = self.begin();
        defer made.end();

        for (ways_out) |signs| {
            if (form.lies and signs[1] == -1) continue;

            const side: BoardSide = .of(signs, form);
            const count = side.count;
            const places = made.scratch(V3, count);
            const uv = made.scratch(V2, count);
            for (side.places[0..count], places, uv) |place, *shown, *own| {
                shown.* = frame.place(form.tapered(place));
                own.* = moved + side.onPicture(place);
            }
            made.face(places, uv, if (side.isFlat()) dye else @min(1, dye * worn));
        }
        made.add(look);
    }

    fn turned(self: *Draft, outline: []const V2, frame: Frame, look: Look, sides: usize, dye: f64) void {
        var made = self.begin();
        defer made.end();

        var widest: f64 = 0;
        const along = made.scratch(f64, outline.len);
        for (outline, along) |place, *far| {
            far.*, const wide = place;
            widest = @max(widest, wide);
        }

        const lines = made.scratch([]const V3, sides + 1);
        const across = made.scratch(f64, sides + 1);
        for (lines, across, 0..) |*line, *far, side| {
            const angle = -angleOf(side % sides, sides);
            const places = made.scratch(V3, outline.len);
            for (outline, places) |at, *place| place.* = frame.place(.{ at[1] * @cos(angle), at[1] * @sin(angle), at[0] });
            line.* = places;
            far.* = wayAround(side, sides, widest);
        }
        made.sheet(lines, across, along, dye);
        made.add(look);
    }

    fn disc(self: *Draft, radius: f64, frame: Frame, look: Look, sides: usize, dye: f64) void {
        const moved = self.anywhere();
        var made = self.begin();
        defer made.end();

        const places = made.scratch(V3, sides);
        const uv = made.scratch(V2, sides);
        for (places, uv, 0..) |*place, *own, side| {
            const angle = -angleOf(side, sides);
            const at: V2 = .{ radius * @cos(angle), radius * @sin(angle) };
            place.* = frame.place(.{ at[0], at[1], 0 });
            own.* = moved + at;
        }
        made.face(places, uv, dye);
        made.add(look);
    }

    fn rod(self: *Draft, places: []const V3, radius: f64, look: Look, sides: usize) void {
        var made = self.begin();
        defer made.end();

        const last = places.len - 1;
        const is_closed = std.meta.eql(nameOf(places[0]), nameOf(places[last]));
        const rings = made.scratch([]const V3, places.len);
        const far = made.scratch(f64, places.len);
        var above: ?V3 = null;
        for (places, rings, far, 0..) |place, *ring, *own, i| {
            const next = if (i < last) places[i + 1] else if (is_closed) places[1] else place;
            const before = if (i > 0) places[i - 1] else if (is_closed) places[last - 1] else place;
            const along = unit(next - before);

            // Each ring is turned as little as possible against the one before.
            const wanted = above orelse if (@abs(along[1]) < 0.9) V3{ 0, 1, 0 } else V3{ 1, 0, 0 };
            above = unit(wanted - along * all(dot(wanted, along)));
            const right = cross(along, above.?);

            const corners = made.scratch(V3, sides + 1);
            for (corners, 0..) |*corner, side| {
                const angle = angleOf(side % sides, sides);
                corner.* = place + (right * all(radius * @cos(angle)) + above.? * all(radius * @sin(angle)));
            }
            ring.* = corners;
            own.* = if (i == 0) 0 else far[i - 1] + length(place - places[i - 1]);
        }

        // Its picture lies along it, so the rings are the points of the sheet and not its lines.
        for (0..places.len - 1) |i| for (0..sides) |side| {
            const across = [2]f64{ wayAround(side, sides, radius), wayAround(side + 1, sides, radius) };
            made.cell(
                .{ rings[i][side], rings[i + 1][side], rings[i + 1][side + 1], rings[i][side + 1] },
                .{ .{ across[0], far[i] }, .{ across[0], far[i + 1] }, .{ across[1], far[i + 1] }, .{ across[1], far[i] } },
                1,
            );
        };
        made.add(look);
    }

    fn take(self: *Draft, other: *const Draft, frame: Frame) void {
        for (other.parts.items) |from| {
            const to = self.partOf(from.look);
            const numbers = self.gpa.alloc(u32, from.corners.items.len) catch @panic("OOM");
            defer self.gpa.free(numbers);

            // Upright things look toward -z, and what is ahead in a frame counts forward.
            const forward: V3 = .{ 1, 1, -1 };
            for (from.corners.items, numbers) |corner, *number| {
                var own = corner;
                own.place = frame.place(corner.place * forward);
                own.out = frame.way(corner.out * forward);
                number.* = to.number(self.gpa, own);
            }
            for (from.indices.items) |index| to.indices.append(self.gpa, numbers[index]) catch @panic("OOM");
        }
    }
};

/// Flat sides that belong together, until all of them are known.
const Faces = struct {
    draft: *Draft,
    memory: std.heap.ArenaAllocator,
    list: std.ArrayList(Face) = .empty,

    /// Seen from outside its places go against the clock. Its `uv` count metres, and grain runs along the second of them.
    const Face = struct { places: []const V3, uv: []const V2, dye: f64, way: V3 };

    fn end(self: *Faces) void {
        self.memory.deinit();
    }

    fn scratch(self: *Faces, comptime Item: type, count: usize) []Item {
        return self.memory.allocator().alloc(Item, count) catch @panic("OOM");
    }

    fn face(self: *Faces, places: []const V3, uv: []const V2, dye: f64) void {
        self.list.append(self.memory.allocator(), .{ .places = places, .uv = uv, .dye = dye, .way = wayOf(places) }) catch @panic("OOM");
    }

    fn cell(self: *Faces, corners: [4]V3, uv: [4]V2, dye: f64) void {
        const own = self.memory.allocator();
        self.face(own.dupe(V3, &corners) catch @panic("OOM"), own.dupe(V2, &uv) catch @panic("OOM"), dye);
    }

    fn sheet(self: *Faces, lines: []const []const V3, across: []const f64, along: []const f64, dye: f64) void {
        for (0..lines.len - 1) |line| for (0..lines[line].len - 1) |point| self.cell(
            .{ lines[line][point], lines[line + 1][point], lines[line + 1][point + 1], lines[line][point + 1] },
            .{
                .{ across[line], along[point] },
                .{ across[line + 1], along[point] },
                .{ across[line + 1], along[point + 1] },
                .{ across[line], along[point + 1] },
            },
            dye,
        );
    }

    /// Gives them to the thing. Large sides say more about how a corner is shaded than small ones.
    fn add(self: *Faces, look: Look) void {
        const own = self.memory.allocator();
        var around: std.AutoHashMapUnmanaged([3]i64, std.ArrayList(V3)) = .empty;
        for (self.list.items) |one| for (one.places) |place| {
            const entry = around.getOrPutValue(own, nameOf(place), .empty) catch @panic("OOM");
            entry.value_ptr.append(own, one.way) catch @panic("OOM");
        };

        const to = self.draft.partOf(look);
        for (self.list.items) |one| {
            if (isNothing(one.way)) continue;
            const out = unit(one.way);

            const numbers = self.scratch(u32, one.places.len);
            for (one.places, one.uv, numbers) |place, uv, *number| number.* = to.number(self.draft.gpa, .{
                .place = place,
                .out = shaded(out, around.get(nameOf(place)).?.items),
                .uv = uv,
                .dye = one.dye,
            });
            for (2..numbers.len) |i| to.indices.appendSlice(self.draft.gpa, &.{ numbers[0], numbers[i - 1], numbers[i] }) catch @panic("OOM");
        }
    }

    /// Sides that meet at less than this angle look as if they were one round side.
    const round = @cos(50.0 / 180.0 * std.math.pi);

    fn shaded(own: V3, ways: []const V3) V3 {
        var sum: V3 = @splat(0);
        for (ways) |way| {
            if (!isNothing(way) and dot(unit(way), own) > round) sum += way;
        }
        return unit(sum);
    }
};

/// Edges are worn, so they are brighter than the rest.
const worn = 1.3;

/// Where the six sides, twelve edges and eight corners of a box look.
const ways_out = found: {
    var found: [26][3]i8 = undefined;
    var count = 0;
    for ([_]i8{ -1, 0, 1 }) |x| for ([_]i8{ -1, 0, 1 }) |y| for ([_]i8{ -1, 0, 1 }) |z| {
        if (x == 0 and y == 0 and z == 0) continue;
        found[count] = .{ x, y, z };
        count += 1;
    };
    break :found found;
};

/// One side of a board, the bevel of an edge between two of them, or that of a corner between three.
const BoardSide = struct {
    signs: [3]i8,
    places: [4]V3,
    count: usize,

    fn of(signs: [3]i8, form: Board) BoardSide {
        var self: BoardSide = .{ .signs = signs, .places = undefined, .count = 4 };
        const half: [3]f64 = form.half;
        var fixed: [3]usize = undefined;
        var fixed_count: usize = 0;
        for (signs, 0..) |sign, axis| if (sign != 0) {
            fixed[fixed_count] = axis;
            fixed_count += 1;
        };
        if (fixed_count == 3) self.count = 3;

        for (self.places[0..self.count], 0..) |*place, i| {
            // A point of a bevel is on the border of one of the sides that it joins.
            const border: ?usize = switch (fixed_count) {
                1 => null,
                2 => fixed[([4]usize{ 0, 1, 1, 0 })[i]],
                else => fixed[i],
            };
            var own: [3]f64 = undefined;
            var free: usize = 0;
            for (&own, signs, half, 0..) |*value, sign, outer, axis| {
                const inner = outer - form.bevel;
                if (sign != 0) {
                    const is_inner = border != null and border != axis;
                    value.* = @as(f64, @floatFromInt(sign)) * if (is_inner) inner else outer;
                } else {
                    value.* = endOf(fixed_count, i, free) * inner;
                    free += 1;
                }
            }
            place.* = own;
        }
        self.lookOut();
        return self;
    }

    /// On which end of an axis along the side its corner `i` is.
    fn endOf(fixed_count: usize, i: usize, free: usize) f64 {
        if (fixed_count == 2) return if (i < 2) -1 else 1;
        return ([4][2]f64{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } })[i][free];
    }

    /// Into the order in which they are seen from outside. The third number goes ahead and not back, so what is right in the world is
    /// wrong here.
    fn lookOut(self: *BoardSide) void {
        const places = self.places[0..self.count];
        var sum: V3 = @splat(0);
        for (places) |place| sum += place;
        if (dot(wayOf(places), sum) > 0) std.mem.reverse(V3, places);
    }

    fn isFlat(self: BoardSide) bool {
        var looks: usize = 0;
        for (self.signs) |sign| looks += @intFromBool(sign != 0);
        return looks == 1;
    }

    fn onPicture(self: BoardSide, place: V3) V2 {
        const is_end = self.signs[0] == 0 and self.signs[1] == 0;
        if (is_end) return .{ place[0], place[1] * 0.2 };
        return .{ if (self.signs[1] == 0) place[1] else place[0], place[2] };
    }
};

/// Sides that small are only there because numbers were rounded, and look anywhere.
fn isNothing(way: V3) bool {
    return length(way) < 1e-10;
}

/// At right angles to a flat side, and as long as twice its size.
fn wayOf(places: []const V3) V3 {
    const first = places[0];
    var way: V3 = @splat(0);
    for (places[1 .. places.len - 1], places[2..]) |one, next| way += cross(one - first, next - first);
    return way;
}

fn nameOf(place: V3) [3]i64 {
    return .{ rounded(place[0] * 1e5), rounded(place[1] * 1e5), rounded(place[2] * 1e5) };
}

fn rounded(value: f64) i64 {
    return @intFromFloat(@floor(value + 0.5));
}

fn angleOf(side: usize, sides: usize) f64 {
    return 2 * std.math.pi * float(side) / float(sides);
}

/// How far it is along something round to there.
fn wayAround(side: usize, sides: usize, radius: f64) f64 {
    return float(side) / float(sides) * 2 * std.math.pi * radius;
}

fn float(count: usize) f64 {
    return @floatFromInt(count);
}
