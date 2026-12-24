const std = @import("std");
const math = @import("math");
const listed = @import("world.zig").listed;

/// Anything that jumps further than this, such as someone who starts again elsewhere, does not glide there.
const longest_glide = 3;

/// An entity between two ticks. `part` is 0 at `before` and 1 at `after`. Only places and angles glide.
pub fn between(comptime T: type, before: *const T, after: *const T, part: f32) T {
    var out = after.*;
    const info = @typeInfo(T).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        const from = @field(before, name);
        const to = @field(after, name);

        if (Field == f32 and comptime listed(T, "angle_fields", name)) {
            const turn = @mod(to - from + std.math.pi, 2 * std.math.pi) - std.math.pi;
            @field(out, name) = from + turn * part;
        } else if (Field == [3]f32 or Field == [2]f32) {
            const Vector = @Vector(@typeInfo(Field).array.len, f32);
            const way = @as(Vector, to) - @as(Vector, from);
            if (math.length(way) < longest_glide) @field(out, name) = @as(Vector, from) + way * @as(Vector, @splat(part));
        }
    }
    return out;
}
