//! Cuts a map into what the GPU draws and what rays walk through. It takes a moment, and needs neither a GPU nor any picture.
const std = @import("std");
const hot = @import("hot");
const scene = @import("scene");
const shaders = @import("shaders");
const layout = @import("map").layout;
const Clusters = @import("clusters.zig").Clusters;
const Kinds = @import("kinds.zig").Kinds;
const Tree = @import("tree.zig").Tree;

/// How a part is drawn. What has holes needs its pictures for that, and through what is clear one sees the rest.
pub const Way = enum { whole, with_holes, clear };

/// Things that follow each other.
pub const Range = struct { first: u32 = 0, count: u32 = 0 };

pub const Cut = struct {
    /// The triangles in groups, and which of them are drawn in each way.
    things: []const shaders.Thing,
    ranges: std.EnumArray(Way, Range),
    vertices: []const shaders.Vertex,
    copies: []const layout.Copy,
    indices: []const u32,
    nodes: []const layout.Node,
    triangles: []const layout.Triangle,
};

/// `ways` says it for each material. The result lives in `arena`.
pub const cut = hot.function("map.cut", cutNow);

fn cutNow(arena: std.mem.Allocator, gpa: std.mem.Allocator, file: scene.Map, ways: []const Way) error{OutOfMemory}!Cut {
    const kinds: Kinds = try .read(arena, gpa, file);
    const clusters: Clusters = try .cut(arena, file, ways, kinds);
    const tree: Tree = try .build(arena, file, ways, kinds);
    return .{
        .things = clusters.things,
        .ranges = clusters.ranges,
        .vertices = kinds.vertices,
        .copies = try copiesOf(arena, file.list(.copies), kinds),
        .indices = clusters.indices,
        .nodes = tree.nodes,
        .triangles = tree.triangles,
    };
}

/// The map itself, then all that `Clusters` gives a number.
fn copiesOf(arena: std.mem.Allocator, placed: []const scene.Copy, kinds: Kinds) ![]const layout.Copy {
    var copies: std.ArrayList(layout.Copy) = .empty;
    try copies.append(arena, .{ .position = .{ 0, 0, 0 }, .right = .{ 1, 0, 0 }, .up = .{ 0, 1, 0 }, .back = .{ 0, 0, 1 } });
    for (placed) |copy| {
        if (kinds.all[copy.kind].len == 0) continue;
        try copies.append(arena, .{ .position = copy.position, .right = copy.right, .up = copy.up, .back = copy.back });
    }
    return copies.items;
}
