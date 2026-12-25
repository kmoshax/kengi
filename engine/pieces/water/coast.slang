// What the shore does to waves. coast.zig and breakers.zig answer the same for whoever swims.
__exported import frame;
__exported import water.layout;

/// The coast at one place, and which way the waves run there.
struct CoastHere {
    CoastPoint point;
    float2 onward;
};

/// How much each of four points in a row counts, `part` of the way from the second to the third (cubic B-spline).
float4 smoothShares(float part) {
    float rest = 1 - part;
    float square = part * part;
    float cube = square * part;
    return float4(rest * rest * rest, 4 - 6 * square + 3 * cube, 1 + 3 * part + 3 * square - 3 * cube, cube) / 6;
}

float4 smoothSlopes(float part) {
    float rest = 1 - part;
    float square = part * part;
    return float4(-rest * rest, 3 * square - 4 * part, 1 + 2 * part - 3 * square, square) / 2;
}

CoastHere coastAt(Sea sea, float2 place) {
    static const int last = coast_side - 1;
    float2 in_grid = clamp(place / sea.coast_spacing + coast_side / 2, 0, last);
    int2 first = int2(in_grid);
    float2 part = in_grid - first;
    float4 across = smoothShares(part.x);
    float4 along = smoothShares(part.y);
    float4 across_slope = smoothSlopes(part.x);
    float4 along_slope = smoothSlopes(part.y);

    float4 sum = 0;
    float2 onward = 0;
    for (int row = 0; row < 4; row++) {
        for (int column = 0; column < 4; column++) {
            int2 at = clamp(first + int2(column, row) - 1, 0, last);
            CoastPoint point = sea.coast[at.y * coast_side + at.x];
            sum += float4(point.depth, point.arrival, point.share, point.chance) * across[column] * along[row];
            onward += point.arrival * float2(across_slope[column] * along[row], across[column] * along_slope[row]);
        }
    }
    CoastPoint point = { sum.x, sum.y, sum.z, sum.w };
    return { point, onward / sea.coast_spacing };
}

/// One wave that comes in at a beach, at one place.
struct Breaker {
    /// From trough to crest, and 0 where there is none.
    float height;
    /// How far its crest is past this place, counted in waves. Less than 0 before it is there.
    float late;
    /// How much of it has broken, from 0 to 1.
    float broken;
    /// Different for each one.
    float number;
};

Breaker breakerAt(Sea sea, CoastPoint point) {
    float since = sea.breaker_beat - point.arrival;
    float number = round(since);
    float in_period = number - sea.breaker_count * floor(number / sea.breaker_count);
    float own = 0.7 + 0.3 * sin(6.283185 * (point.chance * 2 + in_period * 0.618));

    float incoming = sea.breaker_height * point.share * own * smoothstep(breakers_from, 2.5, point.depth);
    float risen = incoming * min(pow(4 / max(point.depth, 0.2), 0.25), 1.5);
    float most = max(point.depth, 0) * 0.6 + incoming * 0.4;
    if (most < 1e-4) return { 0, 0, 0, 0 };
    float too_high = risen / most;
    float height = risen / pow(1 + pow(too_high, 4), 0.25);
    return { height, since - number, smoothstep(0.6, 1.1, too_high), in_period };
}

/// How high the water of a breaker is, from 0 to 1, and how that changes until the next one. It is steep in front and flat behind.
float2 breakerShape(Breaker breaker) {
    float wide = breaker.late < 0 ? lerp(0.16, 0.03, breaker.broken) : lerp(0.16, 0.24, breaker.broken);
    float part = breaker.late / wide;
    float shape = exp(-part * part);
    return float2(shape, -2 * part / wide * shape);
}

float breakerHeight(Breaker breaker) {
    return breaker.height * (breakerShape(breaker).x - breakers_sink_percent / 100.0);
}

/// How much of the waves of the open sea is at a place. They need water below them, and a lake makes a few of its own.
float openShare(Sea sea, CoastPoint point) {
    static const float in_lakes = 0.06;
    float depth = max(point.depth, 0) / (sea.wave_height * 1.5);
    return max(point.share, in_lakes) * (1 - exp(-depth * depth));
}
