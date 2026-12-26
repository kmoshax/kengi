//! Finds skin that lies deep under clothes. Nobody sees it until a body bends, and then it comes through them as a dark spot.
const std = @import("std");
const hot = @import("hot");
const gltf = @import("vrm").gltf;
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Point = vectors.Point;
const Rays = @import("../rays.zig").Rays;
const Sight = @import("seen.zig").Sight;
const Tissue = @import("people").layout.Toon.Tissue;

/// How far, in metres, skin may go on under clothes behind the last place that can be seen. A hand that bends shows some of it.
const deepest = 0.1;
/// In square metres. What is smaller is nothing.
const least = 0.0005;

/// How much skin is too deep, in square metres. `file` is that of a person. Those whose file does not say what is cloth have none.
pub fn skinIn(arena: Allocator, file: []const u8) !f64 {
    const document: gltf.Document = try .read(arena, file);
    var points: Points = .{ .arena = arena, .document = &document };
    var skin: std.ArrayList([3]u32) = .empty;
    var clothes: std.ArrayList([3]u32) = .empty;
    for (document.description.meshes) |mesh| for (mesh.primitives) |part| {
        const tissue = try tissueOf(&document, part) orelse continue;
        const triangles = switch (tissue) {
            .skin => &skin,
            .cloth => &clothes,
            else => continue,
        };
        const first, const count = try points.of(part.attributes.POSITION);
        const corners = try document.numbers(u32, 1, arena, part.indices orelse return error.BrokenFile);
        for (corners) |corner| if (corner[0] >= count) return error.BrokenFile;
        for (0..corners.len / 3) |i| {
            const triangle = corners[i * 3 ..][0..3];
            try triangles.append(arena, .{ first + triangle[0][0], first + triangle[1][0], first + triangle[2][0] });
        }
    };
    if (clothes.items.len == 0) return 0;

    const rays: Rays = try .init(arena, points.all.items, clothes.items);
    const welded = try weld(arena, points.all.items, skin.items);
    const hidden = try measure(arena, &welded, &rays, together.everywhere);
    return if (hidden < least) 0 else hidden;
}

/// Those of all parts. Many parts may share theirs.
const Points = struct {
    arena: Allocator,
    document: *const gltf.Document,
    all: std.ArrayList(Point) = .empty,
    known: std.AutoHashMapUnmanaged(u32, Span) = .empty,

    const Span = struct { u32, u32 };

    /// The number of the first one, and how many there are.
    fn of(self: *Points, list: u32) !Span {
        if (self.known.get(list)) |span| return span;
        const own = try self.document.numbers(f32, 3, self.arena, list);
        const span: Span = .{ @intCast(self.all.items.len), @intCast(own.len) };
        try self.all.appendSlice(self.arena, own);
        try self.known.put(self.arena, list, span);
        return span;
    }
};

fn tissueOf(document: *const gltf.Document, part: gltf.Primitive) !?Tissue {
    const material = try gltf.at(document.description.materials, part.material orelse 0);
    return if (material.extensions.KENGI_tissue) |made_of| made_of.tissue else null;
}

const Skin = struct { points: []const Point, triangles: []const [3]u32 };

/// Points at the same place are one, whatever picture lies on them.
fn weld(arena: Allocator, points: []const Point, triangles: []const [3]u32) !Skin {
    const steps_per_metre = 20_000;
    var numbers: std.AutoHashMapUnmanaged([3]i32, u32) = .empty;
    var welded: std.ArrayList(Point) = .empty;
    const joined = try arena.dupe([3]u32, triangles);
    for (joined) |*triangle| for (triangle) |*corner| {
        const point = points[corner.*];
        var place: [3]i32 = undefined;
        for (&place, point) |*step, value| step.* = @intFromFloat(@round(value * steps_per_metre));

        const known = try numbers.getOrPutValue(arena, place, @intCast(welded.items.len));
        if (known.value_ptr.* == welded.items.len) try welded.append(arena, point);
        corner.* = known.value_ptr.*;
    };
    return .{ .points = welded.items, .triangles = joined };
}

pub const measure = hot.function("tailor.hidden.measure", measureNow);

fn measureNow(gpa: Allocator, skin: *const Skin, clothes: *const Rays, helpers: together.Together) Allocator.Error!f64 {
    const far = try gpa.alloc(f64, skin.points.len);
    defer gpa.free(far);
    const looking: Looking = .{ .sight = .init(clothes), .points = skin.points, .far = far };
    together.each(helpers, far.len, &looking, Looking.look);
    spread(skin, far);

    var hidden: f64 = 0;
    for (skin.triangles) |triangle| {
        const a, const b, const c = triangle;
        if (@min(far[a], far[b], far[c]) <= deepest) continue;
        const from = vectors.from(skin.points[a]);
        const across = vectors.cross(vectors.from(skin.points[b]) - from, vectors.from(skin.points[c]) - from);
        hidden += vectors.length(across) / 2;
    }
    return hidden;
}

const Looking = struct {
    sight: Sight,
    points: []const Point,
    /// How far it is over the skin from each point to one that can be seen.
    far: []f64,

    fn look(self: *const Looking, point: usize) void {
        self.far[point] = if (self.sight.isSeen(vectors.from(self.points[point]))) 0 else std.math.inf(f64);
    }
};

/// From each point to those beside it, until no way gets shorter.
fn spread(skin: *const Skin, far: []f64) void {
    var is_done = false;
    while (!is_done) {
        is_done = true;
        for (skin.triangles) |triangle| for (triangle) |from| for (triangle) |to| {
            const way = far[from] + vectors.distance(vectors.from(skin.points[from]), vectors.from(skin.points[to]));
            if (way >= far[to]) continue;
            far[to] = way;
            is_done = false;
        };
    }
}
