//! Where in its square something stands, and numbers that make each one different: the same as in the shaders.
const layout = @import("layout.zig");

const Pair = @Vector(2, f32);
const Three = @Vector(3, u32);

/// `plantedIn` in trees.slang does the same.
pub fn placeIn(x: i32, z: i32) Pair {
    const own = uneven(.{ @bitCast(x), @bitCast(z), 21 });
    const margin: Pair = @splat(layout.margin);
    const between: Pair = @splat(1 - 2 * layout.margin);
    const corner: Pair = .{ @floatFromInt(x), @floatFromInt(z) };
    return (corner + margin + between * Pair{ own[0], own[1] }) * @as(Pair, @splat(layout.square));
}

/// Three uneven numbers from 0 to 1 for three whole ones. squares.slang names the source.
pub fn uneven(from: Three) @Vector(3, f32) {
    var seed = from *% @as(Three, @splat(1664525)) +% @as(Three, @splat(1013904223));
    mix(&seed);
    seed ^= seed >> @splat(16);
    mix(&seed);
    return @as(@Vector(3, f32), @floatFromInt(seed)) / @as(@Vector(3, f32), @splat(4294967296.0));
}

fn mix(seed: *Three) void {
    seed[0] +%= seed[1] *% seed[2];
    seed[1] +%= seed[2] *% seed[0];
    seed[2] +%= seed[0] *% seed[1];
}
