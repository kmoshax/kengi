// Where the surface is, and which way it looks. waves.zig answers the same for whoever swims.
__exported import frame;
__exported import water.layout;

/// A place in the square of a group, counted in squares.
float2 inSquare(Square square, float2 place) {
    return float2(dot(place, square.axis), dot(place, float2(-square.axis.y, square.axis.x))) / square.side;
}

/// How far the waves of the open sea carry the water that would be at `place` without them. What is smaller than `detail` metres is
/// left out. The last number is how much foam they left there.
float4 movedBy(Sea sea, float2 place, float detail) {
    float4 sum = 0;
    for (uint group = 0; group < lifting_groups; group++) {
        Square square = sea.squares[group];
        float level = log2(detail * square_side / square.side);
        sum += pictures[square.move_picture].SampleLevel(tiled, inSquare(square, place), level);
    }
    return sum;
}

/// How the surface catches light in one pixel.
struct Shape {
    /// How much it rises for each metre along x and z.
    float2 slope;
    /// How much it strays from that inside of the pixel, along any one direction, as a variance.
    float strays;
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
        strays += max(found.w - dot(found.xy, found.xy), 0) * share * share * 0.5;
    }

    // Crests are sharper than troughs, because the water there is pushed together.
    return { slope / max(1 - squeeze, 0.35), strays };
}
