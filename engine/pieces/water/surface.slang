// Where the surface is, and which way it looks. waves.zig answers the same for whoever swims.
__exported import frame;
__exported import water.layout;

/// How much of the waves arrives at a place. reach.zig does the same.
float reachAt(Sea sea, float2 place) {
    float2 in_grid = clamp(place / reach_spacing + reach_side * 0.5 - 0.5, 0, reach_side - 1);
    uint2 first = uint2(in_grid);
    float2 between = in_grid - first;

    float4 found;
    for (uint i = 0; i < 4; i++) {
        uint2 at = min(first + uint2(i & 1, i >> 1), reach_side - 1);
        uint index = at.y * reach_side + at.x;
        found[i] = (sea.reach[index >> 2] >> (8 * (index & 3)) & 255) / 255.0;
    }
    return lerp(lerp(found.x, found.y, between.x), lerp(found.z, found.w, between.x), between.y);
}

/// A place in the square of a group, counted in squares.
float2 inSquare(Square square, float2 place) {
    return float2(dot(place, square.axis), dot(place, float2(-square.axis.y, square.axis.x))) / square.side;
}

/// How far the waves carry the water that would be at `place` without them. What is smaller than `detail` metres is left out.
float3 movedBy(Sea sea, float2 place, float detail) {
    float3 sum = 0;
    for (uint group = 0; group < lifting_groups; group++) {
        Square square = sea.squares[group];
        float level = log2(detail * square_side / square.side);
        sum += pictures[square.move_picture].SampleLevel(tiled, inSquare(square, place), level).xyz;
    }
    return sum * reachAt(sea, place);
}

/// How the surface catches light in one pixel.
struct Shape {
    /// Of all that can be seen.
    float3 normal;
    /// How much the normal strays from that inside of the pixel, as a variance.
    float strays;
    /// How much the waves push the water together: 0 where it is flat, and about 1 where a crest breaks.
    float squeeze;
};

/// Only in a pixel shader, because it asks the pixels around how much of the water one of them shows.
Shape shapeAt(Sea sea, float2 place, float reach) {
    // Even where no wave arrives, the wind makes ripples.
    static const float always = 0.3;

    float2 slope = 0;
    float strays = 0;
    float squeeze = 0;
    for (uint group = 0; group < group_count; group++) {
        Square square = sea.squares[group];
        float4 found = pictures[square.slope_picture].Sample(tiled, inSquare(square, place));
        float share = group < lifting_groups ? reach : lerp(always, 1, reach);
        slope += found.xy * share;
        squeeze += found.z * share;
        strays += found.w * share * share;
    }

    // Crests are sharper than troughs, because the water there is pushed together.
    slope /= max(1 - squeeze, 0.35);
    return { normalize(float3(-slope.x, 1, -slope.y)), strays, squeeze };
}
