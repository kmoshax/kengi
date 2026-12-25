// How high the ground is, for whatever stands on it.
__exported import frame;

struct Ground {
    float height;
    /// How much it rises for each metre along x and z.
    float2 slope;
};

/// The nearest points of the ground, `part` of the way between the middle two of four in a row.
struct Shares {
    float4 height;
    float4 slope;
};

Shares sharesOf(float part) {
    float square = part * part;
    float cube = square * part;
    Shares shares;
    shares.height = 0.5 * float4(-part + 2 * square - cube, 2 - 5 * square + 3 * cube, part + 4 * square - 3 * cube, cube - square);
    shares.slope = 0.5 * float4(-1 + 4 * part - 3 * square, -10 * part + 9 * square, 1 + 8 * part - 9 * square, 3 * square - 2 * part);
    return shares;
}

/// Smooth through all points, the way of Catmull and Rom. pieces/hills/hills.zig does the same.
Ground groundAt(float2 place) {
    int side = int(frame.heights_side);
    float2 in_points = place / heights_apart + side / 2;
    int2 first = int2(floor(in_points)) - 1;
    Shares across = sharesOf(frac(in_points.x));
    Shares along = sharesOf(frac(in_points.y));

    Ground ground = { 0, float2(0) };
    for (int row = 0; row < 4; row++) {
        int line = clamp(first.y + row, 0, side - 1) * side;
        int4 columns = clamp(first.x + int4(0, 1, 2, 3), 0, side - 1);
        float4 points = float4(frame.heights[line + columns.x], frame.heights[line + columns.y], frame.heights[line + columns.z], frame.heights[line + columns.w]);
        float height = dot(points, across.height);
        ground.height += along.height[row] * height;
        ground.slope.x += along.height[row] * dot(points, across.slope) / heights_apart;
        ground.slope.y += along.slope[row] * height / heights_apart;
    }
    return ground;
}

float3 groundNormal(float2 slope) {
    return normalize(float3(-slope.x, 1, -slope.y));
}
