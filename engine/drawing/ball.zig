const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const V3 = math.V3;

/// A ball around something, to find out fast who sees it.
pub const Ball = struct {
    middle: V3,
    radius: f32,

    /// Around triangles. `corners` are their places among the vertices.
    pub fn around(vertices: []const shaders.Vertex, corners: []const u32) Ball {
        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        for (corners) |corner| {
            const at: V3 = vertices[corner].position;
            low = @min(low, at);
            high = @max(high, at);
        }
        return .{ .middle = (low + high) * math.splat(0.5), .radius = math.length(high - low) * 0.5 };
    }
};
