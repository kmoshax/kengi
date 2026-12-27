//! Cuts a map into what the GPU draws and what rays walk through. It takes a moment, and needs neither a GPU nor any picture.
const std = @import("std");
const hot = @import("hot");
const scene = @import("scene");
const shaders = @import("shaders");
const layout = @import("map").layout;
pub const Bunch = @import("clusters.zig").Bunch;
const Clusters = @import("clusters.zig").Clusters;
pub const Tile = @import("clusters.zig").Tile;
pub const Kinds = @import("kinds.zig").Kinds;
pub const thin = @import("kinds.zig").thin;
const Tree = @import("tree.zig").Tree;

/// How a part is drawn. What has holes needs its pictures for that, and through what is clear one sees the rest.
pub const Way = enum { whole, with_holes, clear };

/// Things that follow each other.
pub const Range = struct { first: u32 = 0, count: u32 = 0 };

pub const Cut = struct {
    /// The triangles in groups, and which of them are drawn in each way wherever somebody is.
    things: []const shaders.Thing,
    ranges: std.EnumArray(Way, Range),
    /// The rest of a large map.
    tiles: []const Tile,
    bunches: []const Bunch,
    vertices: []const shaders.Vertex,
    copies: []const layout.Copy,
    indices: []const u32,
    nodes: []const layout.Node,
    triangles: []const layout.Triangle,
};

/// `ways` says it for each material. The result lives in `arena`.
pub const cut = hot.function("map.cut", cutNow);

fn cutNow(arena: std.mem.Allocator, file: scene.Map, ways: []const Way, kinds: Kinds) error{OutOfMemory}!Cut {
    const clusters: Clusters = try .cut(arena, file, ways, kinds);
    const tree: Tree = try .build(arena, file, ways, kinds);
    return .{
        .things = clusters.things,
        .ranges = clusters.ranges,
        .tiles = clusters.tiles,
        .bunches = clusters.bunches,
        .vertices = kinds.vertices,
        .copies = try copiesOf(arena, file),
        .indices = clusters.indices,
        .nodes = tree.nodes,
        .triangles = tree.triangles,
    };
}

/// The map itself, then all copies, by the numbers that `Clusters` gives them.
fn copiesOf(arena: std.mem.Allocator, map: scene.Map) ![]const layout.Copy {
    const dyes = map.list(.dyes);
    var copies: std.ArrayList(layout.Copy) = .empty;
    try copies.append(arena, .{ .position = .{ 0, 0, 0 }, .right = .{ 1, 0, 0 }, .up = .{ 0, 1, 0 }, .back = .{ 0, 0, 1 }, .dye = dyeOf(dyes, 0) });
    for (map.list(.copies), 1..) |copy, number| {
        try copies.append(arena, .{ .position = copy.position, .right = copy.right, .up = copy.up, .back = copy.back, .dye = dyeOf(dyes, number) });
    }
    return copies.items;
}

fn dyeOf(dyes: []const scene.Dye, number: usize) [3]f32 {
    return if (dyes.len == 0) .{ 1, 1, 1 } else dyes[number].color;
}
