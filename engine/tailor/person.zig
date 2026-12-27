//! Somebody who is made: a head on a body, what they wear, and in the end all of it as one mesh.
const std = @import("std");
const hot = @import("hot");
const bones = @import("bones.zig");
const face_kit = @import("scans/face_kit.zig");
const face_map = @import("head/face_map.zig");
const hand_map = @import("hand/hand_map.zig");
const make_human = @import("scans/make_human.zig");
const mesh = @import("whole/mesh.zig");
const moving = @import("whole/moving.zig");
const normals = @import("whole/normals.zig");
const obj = @import("scans/obj.zig");
const pieces = @import("cloth/piece.zig");
const regions = @import("head/regions.zig");
const seen = @import("whole/seen.zig");
const sewing = @import("head/sewing.zig");
const sky = @import("whole/sky.zig");
const strands = @import("head/strands.zig");
const together = @import("together.zig");
const vectors = @import("vectors.zig");
const Allocator = std.mem.Allocator;
const Bone = bones.Bone;
const Hand = @import("hand/hand.zig").Hand;
const Holds = bones.Holds;
const Layer = @import("cloth/under.zig").Layer;
const Mesh = mesh.Mesh;
const Naked = make_human.Naked;
const Point = vectors.Point;
const Polygons = obj.Polygons;
const Rays = @import("rays.zig").Rays;
const Scans = @import("scans/scans.zig").Scans;
const Side = bones.Side;
const Skeleton = @import("skeleton.zig").Skeleton;
const Tissue = @import("people").layout.Toon.Tissue;
const V2 = vectors.V2;
const V3 = vectors.V3;
const Vertex = mesh.Vertex;
const all = vectors.all;
const from = vectors.from;
const kept = vectors.kept;

pub const Part = union(enum) { trunk, head, arm: Side, leg: Side };

pub const Person = struct {
    /// Whatever is made for them stays as long as they do.
    arena: Allocator,
    scans: *const Scans,
    /// Their feet are so far above the ground as their soles are thick.
    body: Naked,
    soles: f64,
    sewn: sewing.Sewn,
    pieces: std.ArrayList(*pieces.Piece) = .empty,

    pub fn init(arena: Allocator, scans: *const Scans, soles: f64) !Person {
        var body = scans.body;
        body.joints.raise(soles);
        const raised = try arena.dupe(Point, body.points);
        for (raised) |*point| point[1] = @floatCast(point[1] + soles);
        body.points = raised;

        // The head goes to where the body has its eyes.
        const head = &scans.head;
        const eyes = [2]V3{ body.joints.at(.leftEye), body.joints.at(.rightEye) };
        const balls = [2]V3{ face_kit.middleOfEye(head.points, face_kit.eyes[0]), face_kit.middleOfEye(head.points, face_kit.eyes[1]) };
        const shift = vectors.middle(&eyes) - vectors.middle(&balls);
        const points = try arena.dupe(Point, head.points);
        for (points) |*point| point.* = kept(from(point.*) + shift);

        return .{ .arena = arena, .scans = scans, .body = body, .soles = soles, .sewn = try sewing.sew(arena, points, head.places, head.polygons, &body) };
    }

    pub fn joint(self: *const Person, bone: Bone) V3 {
        return self.body.joints.at(bone);
    }

    pub fn start(self: *Person, stuff: pieces.Stuff) !*pieces.Piece {
        const piece = try self.arena.create(pieces.Piece);
        piece.* = .{ .stuff = stuff };
        try self.pieces.append(self.arena, piece);
        return piece;
    }

    /// The skin of a part of them. The body has a head of its own below the one that everybody sees.
    pub fn skin(self: *const Person, part: Part) !Layer {
        return switch (part) {
            .head => self.skinOfHead(),
            .trunk => self.skinOf(Trunk{
                .by_arms = try self.sharesOf(bones.ofArm(.left).unionWith(bones.ofArm(.right))),
                .by_head = try self.sharesOf(.initOne(.head)),
            }),
            .arm => |side| self.skinOf(Limb{ .shares = try self.sharesOf(bones.ofArm(side)) }),
            .leg => |side| self.skinOf(Limb{ .shares = try self.sharesOf(bones.ofLeg(side)) }),
        };
    }

    /// The same, but nothing moves with the hand or the foot. A sleeve ends at a wrist and stays where it is when that bends.
    pub fn limb(self: *const Person, part: Part) !Layer {
        const last = switch (part) {
            .arm => |side| side.bone("LowerArm"),
            .leg => |side| side.bone("LowerLeg"),
            .trunk, .head => return self.skin(part),
        };
        var layer = try self.skin(part);
        const holds = try self.arena.dupe(Holds, layer.holds);
        for (holds) |*hold| {
            var beyond = bones.beyond_limbs.iterator();
            while (beyond.next()) |bone| {
                hold.getPtr(last).* += hold.get(bone);
                hold.set(bone, 0);
            }
        }
        layer.holds = holds;
        return layer;
    }

    fn skinOfHead(self: *const Person) !Layer {
        var triangles: std.ArrayList([3]u32) = .empty;
        for (0..self.sewn.head.ends.len) |number| {
            if (face_kit.isSkin(number)) try obj.fan(self.arena, &triangles, self.sewn.head.of(number));
        }
        const holds = try self.arena.alloc(Holds, self.sewn.points.len);
        @memset(holds, bones.heldBy(.head));
        return .{ .rays = try .init(self.arena, self.sewn.points, triangles.items), .holds = holds };
    }

    fn skinOf(self: *const Person, wanted: anytype) !Layer {
        var triangles: std.ArrayList([3]u32) = .empty;
        for (0..self.body.polygons.ends.len) |number| {
            const polygon = self.body.polygons.of(number);
            if (wanted.has(polygon)) try obj.fan(self.arena, &triangles, polygon);
        }
        return .{ .rays = try .init(self.arena, self.body.points, triangles.items), .holds = self.body.holds };
    }

    /// How much these bones hold each point, all of them together.
    fn sharesOf(self: *const Person, set: bones.Set) ![]const f64 {
        const shares = try self.arena.alloc(f64, self.body.holds.len);
        @memset(shares, 0);
        var left = set.iterator();
        while (left.next()) |bone| {
            for (shares, self.body.holds) |*share, *holds| share.* += holds.get(bone);
        }
        return shares;
    }
};

/// It ends where the arms begin to hold it.
const Trunk = struct {
    by_arms: []const f64,
    by_head: []const f64,

    fn has(self: Trunk, polygon: []const obj.Corner) bool {
        for (polygon) |corner| if (self.by_arms[corner.point] >= 0.5 or self.by_head[corner.point] >= 0.2) return false;
        return true;
    }
};

/// It goes a little further than its bones do.
const Limb = struct {
    shares: []const f64,

    fn has(self: Limb, polygon: []const obj.Corner) bool {
        for (polygon) |corner| if (self.shares[corner.point] > 0.12) return true;
        return false;
    }
};

/// All of somebody, ready to be written down.
pub const Whole = struct {
    skeleton: Skeleton,
    mesh: Mesh,
    /// Where a beard grows, and where age folds the skin.
    face: []const face_map.Pixel,
    /// Nails, lines, tendons and veins.
    hand: []const hand_map.Pixel,
    /// First come the shapes of the face, and then those who can wear this body.
    targets: []const moving.Target,
};

/// How much of each scanned person somebody has. Most are between -1.5 and 1.5.
pub const Mix = []const f64;

/// `thickness` has a function `at(V3) f64` that says how thick hair grows, measured from the middle between the ears.
pub fn finish(person: *const Person, mixes: []const Mix, hair: strands.Hair, thickness: anytype) !Whole {
    const arena = person.arena;
    const head = &person.scans.head;
    const sewn = &person.sewn;

    const worn = try pieces.worn(arena, person.pieces.items);
    const body = if (person.pieces.items.len == 0) sewn.body else try seen.uncovered(arena, sewn.points, &sewn.body, &worn.rays, together.everywhere);
    const resting_normals = try arena.alloc(Point, sewn.points.len);
    const polygons = [2]Polygons{ sewn.head, body };
    findNormals(resting_normals, sewn.points, &polygons);

    const marks = marksOf(sewn);
    const eyes = [2]V3{ face_kit.middleOfEye(sewn.points, face_kit.eyes[0]), face_kit.middleOfEye(sewn.points, face_kit.eyes[1]) };
    var joints = person.body.joints;
    joints.begins.set(.leftEye, eyes[0]);
    joints.begins.set(.rightEye, eyes[1]);

    const grows: Grows(@TypeOf(thickness)) = .{ .from = marks.middleOfEars(), .thickness = thickness };
    const hands = [2]Hand{ .init(&person.body.joints, person.body.points, .left), .init(&person.body.joints, person.body.points, .right) };
    var making: Making = .{
        .arena = arena,
        .sewn = sewn,
        .normals = resting_normals,
        .marks = &marks,
        .hands = &hands,
        .eyes = eyes,
        .head_at = joints.at(.head),
    };
    try making.addScanned(body, hair, grows);
    try making.addHair(hair, grows, &worn);
    for (person.pieces.items) |piece| try making.addPiece(piece);

    const whole: Mesh = .{ .vertices = making.vertices.items, .skin_end = making.skin_end, .hair_end = making.hair_end, .parts = making.parts.items };
    const jaw_open = try sewn.followed(arena, head.shape("jawOpen") orelse return error.NoJaw);
    try sky.watch(arena, making.vertices.items, &whole, jaw_open, together.everywhere);

    const moves = try arena.alloc([]const Point, head.shapes.len + mixes.len);
    for (moves[0..head.shapes.len], head.shapes) |*move, shape| move.* = try sewn.followed(arena, shape.moves);
    for (moves[head.shapes.len..], mixes) |*move, mix| move.* = try sewn.followed(arena, try head.somebody(arena, mix));
    const targets = try arena.alloc(moving.Target, moves.len);
    const skin: moving.Skin = .{ .points = sewn.points, .normals = resting_normals, .polygons = polygons, .moves = moves };
    try moving.follow(arena, &whole, &skin, targets, together.everywhere);

    const face = try arena.alloc(face_map.Pixel, face_map.size * face_map.size);
    face_map.draw(&marks, face, together.everywhere);
    const hand = try arena.alloc(hand_map.Pixel, hand_map.size * hand_map.size);
    hand_map.draw(&hands[0], try skinOnPicture(arena, &hands[0], &whole), hand, together.everywhere);
    return .{ .skeleton = .init(&joints), .mesh = whole, .face = face, .hand = hand, .targets = targets };
}

/// All that is seen of one hand.
fn skinOnPicture(arena: Allocator, hand: *const Hand, whole: *const Mesh) ![]const hand_map.Triangle {
    var found: std.ArrayList(hand_map.Triangle) = .empty;
    for (whole.parts) |part| {
        if (part.tissue != .skin) continue;
        for (part.triangles) |corners| {
            var triangle: hand_map.Triangle = undefined;
            const is_hand = for (corners, &triangle.on, &triangle.at, &triangle.normals) |corner, *on, *at, *normal| {
                const vertex = &whole.vertices[corner];
                if (hand.shareOf(&vertex.holds) < 0.05) break false;
                on.* = (vertex.place - V2{ make_human.hands.middle, make_human.hands.low }) / @as(V2, @splat(make_human.hands.size));
                at.* = vertex.at;
                normal.* = vertex.normal;
            } else true;
            if (is_hand) try found.append(arena, triangle);
        }
    }
    return found.items;
}

pub const findNormals = hot.function("tailor.normals.find", normals.find);

fn marksOf(sewn: *const sewing.Sewn) regions.Marks {
    var marks: regions.Marks = undefined;
    for (&marks.at, face_kit.landmarks) |*at, point| at.* = from(sewn.points[point]);
    for (&marks.on, face_kit.landmarks) |*on, point| on.* = for (sewn.head.corners) |corner| {
        if (corner.point == point) break placeOf(sewn, corner);
    } else unreachable;
    return marks;
}

fn placeOf(sewn: *const sewing.Sewn, corner: obj.Corner) V2 {
    return @as(@Vector(2, f32), sewn.places[corner.place]);
}

fn Grows(comptime Thickness: type) type {
    return struct {
        from: V3,
        thickness: Thickness,

        pub fn at(self: @This(), place: V3) f64 {
            return self.thickness.at(place - self.from);
        }
    };
}

const Making = struct {
    arena: Allocator,
    sewn: *const sewing.Sewn,
    normals: []const Point,
    marks: *const regions.Marks,
    hands: *const [2]Hand,
    eyes: [2]V3,
    head_at: V3,

    vertices: std.ArrayList(Vertex) = .empty,
    parts: std.ArrayList(Mesh.Part) = .empty,
    skin_end: usize = 0,
    hair_end: usize = 0,

    /// Everything that was scanned. All that is made of the same is one part.
    fn addScanned(self: *Making, body: Polygons, hair: strands.Hair, grows: anytype) !void {
        var triangles: std.EnumArray(Tissue, std.ArrayList([3]u32)) = .initFill(.empty);
        for (face_kit.parts) |part| {
            const polygons = self.sewn.head.part(part.polygons.first, part.polygons.last);
            if (part.tissue == .skin) {
                try self.addSkin(triangles.getPtr(.skin), polygons, hair, grows);
            } else try self.addPolygons(triangles.getPtr(part.tissue), polygons);
        }
        try self.addSkin(triangles.getPtr(.skin), body.each(), hair, grows);

        for ([_]Tissue{ .skin, .gums, .teeth, .eye, .tears, .lids }) |tissue| {
            try self.parts.append(self.arena, .{ .tissue = tissue, .triangles = triangles.get(tissue).items });
        }
        self.skin_end = self.vertices.items.len;
    }

    /// Hair leaves its shade on the skin.
    fn addSkin(self: *Making, triangles: *std.ArrayList([3]u32), polygons: Polygons.Range, hair: strands.Hair, grows: anytype) !void {
        const first = self.vertices.items.len;
        try self.addPolygons(triangles, polygons);

        const skin = self.vertices.items[first..];
        const looks = try self.arena.alloc(regions.Look, skin.len);
        look(self.marks, skin, looks);
        for (skin, looks) |*vertex, *known| {
            for (self.hands) |*hand| {
                const share = hand.shareOf(&vertex.holds);
                if (share == 0) continue;
                const seen_there = hand.lookAt(vertex.at, vertex.normal);
                known.blood += seen_there.blood * share;
                known.dark += seen_there.dark * share;
            }
            known.dark = @max(known.dark, hair.shade * grows.at(vertex.at));
            vertex.look = known.steps();
        }
    }

    fn addPolygons(self: *Making, triangles: *std.ArrayList([3]u32), polygons: Polygons.Range) !void {
        var known: std.AutoHashMapUnmanaged(obj.Corner, u32) = .empty;
        var left = polygons;
        while (left.take()) |polygon| {
            var first: u32 = 0;
            var last: u32 = 0;
            for (polygon, 0..) |corner, i| {
                const entry = try known.getOrPutValue(self.arena, corner, @intCast(self.vertices.items.len));
                const vertex = entry.value_ptr.*;
                if (vertex == self.vertices.items.len) try self.vertices.append(self.arena, self.scanned(corner));
                if (i == 0) first = vertex;
                if (i >= 2) try triangles.append(self.arena, .{ first, last, vertex });
                last = vertex;
            }
        }
    }

    fn scanned(self: *const Making, corner: obj.Corner) Vertex {
        const at = from(self.sewn.points[corner.point]);
        const eye = face_kit.eyeOf(corner.point);
        return .{
            .at = at,
            .normal = from(self.normals[corner.point]),
            .place = if (eye) |side| seenOnEye(at, self.eyes[side]) else placeOf(self.sewn, corner),
            .holds = .of(if (eye) |side| bones.heldBy(bones.sides[side].bone("Eye")) else self.holdsAt(at, corner.point)),
            .bound = .{ .corners = @splat(corner.point), .shares = .{ 1, 0, 0 } },
        };
    }

    /// The chin belongs to the head, however low it is, and the nape to the neck.
    fn holdsAt(self: *const Making, at: V3, point: u32) Holds {
        const way = at - self.head_at;
        const by_head = vectors.smooth(-0.094, -0.009, way[1] + 0.55 * way[2]);
        const others = self.sewn.holds[point] orelse bones.heldBy(.neck);
        return bones.mixed(&.{ &bones.heldBy(.head), &others }, &.{ by_head, 1 - by_head });
    }

    fn addHair(self: *Making, hair: strands.Hair, grows: anytype, worn: *const Layer) !void {
        const skin = try self.trianglesOfScan(self.parts.items[0].triangles);
        const rays: Rays = try .init(self.arena, self.sewn.points, skin);
        const ground: strands.Ground = .{ .points = self.sewn.points, .skin = &rays };

        var grown: std.ArrayList(strands.Strand) = .empty;
        try strands.growHair(self.arena, &grown, hair, ground, Covered{ .by = worn }, grows);
        try strands.growBrows(self.arena, &grown, self.marks, ground);
        var lashes = self.sewn.head.part(face_kit.lashes.first, face_kit.lashes.last);
        try strands.growLashes(self.arena, &grown, &lashes, self.sewn.places, self.sewn.points, self.eyes);

        // From far away only the first of them are drawn, so the first ones have to be from everywhere.
        var dice: @import("dice.zig").Dice = .{ .state = 3 };
        dice.shuffle(strands.Strand, grown.items);
        var triangles: std.ArrayList([3]u32) = .empty;
        for (grown.items) |*strand| try self.addStrand(&triangles, strand);
        try self.parts.append(self.arena, .{ .tissue = .hair, .triangles = triangles.items });
        self.hair_end = self.vertices.items.len;
    }

    fn trianglesOfScan(self: *const Making, triangles: []const [3]u32) ![]const [3]u32 {
        const known = try self.arena.dupe([3]u32, triangles);
        for (known) |*triangle| for (triangle) |*corner| {
            corner.* = self.vertices.items[corner.*].bound.?.corners[0];
        };
        return known;
    }

    /// Two points beside each other for each place along it. The shader pulls them apart.
    fn addStrand(self: *Making, triangles: *std.ArrayList([3]u32), strand: *const strands.Strand) !void {
        const points = strand.points[0..strand.count];
        for (points, strand.bound[0..strand.count], 0..) |at, bound, i| {
            const first: u32 = @intCast(self.vertices.items.len);
            const way = points[@min(i + 1, points.len - 1)] - points[i -| 1];
            const along = vectors.float(i) / vectors.float(points.len - 1);
            for ([_]f64{ -1, 1 }) |side| try self.vertices.append(self.arena, .{
                .at = at,
                .normal = vectors.unit(way),
                .place = .{ side * strand.width * 0.5, along },
                .holds = .of(bones.heldBy(.head)),
                .look = (regions.Look{ .lips = strand.random, .blood = strand.darkness }).steps(),
                .bound = bound,
            });
            if (i > 0) try triangles.appendSlice(self.arena, &.{ .{ first - 2, first - 1, first }, .{ first - 1, first + 1, first } });
        }
    }

    fn addPiece(self: *Making, piece: *const pieces.Piece) !void {
        const first: u32 = @intCast(self.vertices.items.len);
        for (piece.points.items, piece.normals.items, piece.places.items, piece.holds.items) |at, normal, place, holds| {
            try self.vertices.append(self.arena, .{ .at = at, .normal = normal, .place = place, .holds = .of(holds) });
        }
        const triangles = try self.arena.dupe([3]u32, piece.triangles.items);
        for (triangles) |*triangle| for (triangle) |*corner| {
            corner.* += first;
        };
        try self.parts.append(self.arena, .{ .tissue = .cloth, .stuff = piece.stuff, .triangles = triangles });
    }
};

/// Hair does not grow through what lies on it.
const Covered = struct {
    by: *const Layer,

    pub fn covers(self: Covered, at: V3, normal: V3) bool {
        const far = 0.05;
        return self.by.hit(at + normal * all(far), -normal, far) != null;
    }
};

/// Where a point is on an eyeball, seen from in front. The edge of the eyeball is 1.
fn seenOnEye(at: V3, middle: V3) V2 {
    const x, const y, const z = @as([3]f64, vectors.unit(at - middle));
    const aside = @sqrt(x * x + y * y);
    // Whatever is behind the middle must not look like a second iris.
    const away = if (z >= 0 or aside == 0) 1 else (2 - aside) / aside;
    return .{ x * away, y * away };
}

/// What skin is like in different places. `looks` gets one for each vertex.
pub const look = hot.function("tailor.person.look", lookNow);

fn lookNow(marks: *const regions.Marks, vertices: []const Vertex, looks: []regions.Look) void {
    const known: regions.Regions = .init(marks);
    for (vertices, looks) |*vertex, *to| {
        // Only the face has marks around it, and pictures of other parts begin at 1.
        to.* = if (vertex.place[0] <= 1) known.lookAt(vertex.at, vertex.place) else .{};
    }
}
