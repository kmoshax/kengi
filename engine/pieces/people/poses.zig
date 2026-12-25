//! Where the points of somebody are in poses that show whether fewer triangles still do: they do not have to look like anybody.
const std = @import("std");
const math = @import("math");
const parts = @import("parts.zig");
const Parts = parts.Parts;
const rotation = math.rotation;
const Place = rotation.Place;
const Q = rotation.Q;
const V3 = math.V3;

/// Every node is turned so far from the one above it, so that all that hangs on different nodes comes apart.
const curl = 0.6;

/// As in the file, then with the mouth open, the eyes closed and everything curled up, and then curled to the side.
pub fn trying(arena: std.mem.Allocator, model: Parts) ![]const []const V3 {
    const resting = try arena.alloc(V3, model.vertices.len);
    for (model.vertices, resting) |vertex, *point| point.* = vertex.position;

    const moving = try arena.dupe(V3, resting);
    for (model.faces) |face| {
        if (face.expression != .aa and face.expression != .blink) continue;
        for (face.moves) |move| moving[move.vertex] += @as(V3, move.position);
    }
    return arena.dupe([]const V3, &.{
        resting,
        try carried(arena, model, moving, rotation.rx(curl)),
        try carried(arena, model, resting, rotation.rz(curl)),
    });
}

/// The points, taken along by nodes that are all turned by `turn`.
fn carried(arena: std.mem.Allocator, model: Parts, points: []const V3, turn: Q) ![]const V3 {
    const places = try arena.alloc(Place, model.nodes.len);
    for (model.nodes, places) |node, *place| {
        const above: Place = if (node.parent) |parent| places[parent] else .{};
        place.* = rotation.join(above, .{ .q = rotation.mul(node.rotation, turn), .p = node.position, .s = node.scale });
    }

    const out = try arena.dupe(V3, points);
    const is_done = try arena.alloc(bool, points.len);
    @memset(is_done, false);
    for (model.pieces) |piece| {
        for (model.indices[piece.first..][0..piece.count]) |index| {
            if (is_done[index]) continue;
            is_done[index] = true;
            out[index] = carriedPoint(model, places, piece.first_joint, index, points[index]);
        }
    }
    return out;
}

fn carriedPoint(model: Parts, places: []const Place, first_joint: u32, index: u32, point: V3) V3 {
    const vertex = model.vertices[index];
    var sum: V3 = @splat(0);
    for (vertex.joints, vertex.weights) |number, weight| {
        if (weight == 0) continue;
        const joint = model.joints[first_joint + number];
        const place = places[joint.node];
        const held = place.p + rotation.turn(place.q, place.s * inverted(joint.inverse, point));
        sum += held * math.splat(@as(f32, @floatFromInt(weight)) / 255);
    }
    return sum;
}

fn inverted(inverse: [16]f32, point: V3) V3 {
    var out: V3 = inverse[12..15].*;
    inline for (0..3) |k| out += @as(V3, inverse[k * 4 ..][0..3].*) * math.splat(point[k]);
    return out;
}
