const std = @import("std");
const vectors = @import("../vectors.zig");
const Point = vectors.Point;
const Polygons = @import("../scans/obj.zig").Polygons;
const all = vectors.all;
const from = vectors.from;
const kept = vectors.kept;

/// For each point, the mean of the polygons around it, each as much as its angle there.
pub fn find(normals: []Point, points: []const Point, polygons: []const Polygons) void {
    @memset(normals, @splat(0));
    for (polygons) |some| for (0..some.ends.len) |number| {
        const polygon = some.of(number);
        for (polygon, 0..) |corner, i| {
            const here = from(points[corner.point]);
            const ahead = from(points[polygon[(i + 1) % polygon.len].point]) - here;
            const back = from(points[polygon[(i + polygon.len - 1) % polygon.len].point]) - here;
            const across = vectors.cross(ahead, back);
            const size = vectors.length(across);
            if (size < 1e-14) continue;

            const angle = std.math.atan2(size, vectors.dot(ahead, back));
            const sum = &normals[corner.point];
            sum.* = kept(from(sum.*) + across / all(size) * all(angle));
        }
    };
    for (normals) |*normal| {
        const size = vectors.length(from(normal.*));
        if (size > 0) normal.* = kept(from(normal.*) / all(size));
    }
}
