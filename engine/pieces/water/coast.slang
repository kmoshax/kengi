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

/// How much of the open sea is at a place, from 0 on the grid to 1 beyond it.
float beyondCoast(Sea sea, float2 place) {
    float2 to_edge = sea.coast_spacing * (coast_side / 2 - 1) - abs(place);
    return 1 - saturate(min(to_edge.x, to_edge.y) / (coast_fades * sea.coast_spacing));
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
    float beyond = beyondCoast(sea, place);
    point.depth = lerp(point.depth, open_sea_depth, beyond);
    point.share = lerp(point.share, 1, beyond);
    return { point, onward / sea.coast_spacing };
}

/// How far the tide has lifted the water at a place. water.zig does the same.
float risenAt(Body body, float2 place) {
    if (body.spared.steep == 0) return body.risen;
    return min(max((length(place - body.spared.middle) - body.spared.within) * body.spared.steep, 0), body.risen);
}

/// Where its surface would be without waves.
float levelAt(Body body, float2 place) {
    return body.level + risenAt(body, place);
}

/// A pool is equally deep everywhere and has no shore.
CoastHere coastOf(Sea sea, Body body, float2 place) {
    if (body.is_sea != 0) {
        CoastHere here = coastAt(sea, place);
        here.point.depth += risenAt(body, place);
        return here;
    }
    return { { body.depth, 0, body.share, 0 }, float2(0) };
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

/// The one that is nearest to this place, or one that came in so many `before` it.
Breaker breakerAt(Sea sea, CoastPoint point, int before = 0) {
    float since = sea.breaker_beat - point.arrival;
    float number = round(since) - before;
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

Breaker breakerOf(Sea sea, Body body, CoastPoint point) {
    if (body.is_sea != 0) return breakerAt(sea, point);
    return { 0, 0, 0, 0 };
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

/// What the last breakers did to the sand at one place.
struct Beach {
    /// How wet it is, from 1 right after the water left it.
    float wet;
    /// The same for the skin of water that mirrors. It is gone much sooner.
    float shiny;
    /// 1 where there is no water at this moment.
    float dry;
    /// Small foam where one of them went farthest.
    float rim;
};

/// `ground` is how high the sand is above the level of the sea.
Beach beachAt(Sea sea, CoastPoint point, float ground) {
    static const int remembered = 5;
    static const float sink = breakers_sink_percent / 100.0;
    static const float shines_above = 4;
    static const float shines_below = 16;
    static const float rim_width = 0.012;

    Beach beach = { 0, 0, 1, 0 };
    for (int before = 0; before < remembered; before++) {
        Breaker breaker = breakerAt(sea, point, before);
        float highest = breaker.height * (1 - sink);
        float strays = (ground - highest) / rim_width;
        float seconds = breaker.late * sea.breaker_pause;
        float fresh = saturate(1 - seconds / (remembered * sea.breaker_pause));
        if (breaker.late > 0) beach.rim = max(beach.rim, 0.5 * exp(-strays * strays) * fresh * fresh * breaker.broken);

        // When its water falls below the sand here.
        float level = ground / max(breaker.height, 1e-4) + sink;
        if (level >= 1) continue;
        float wide = sqrt(-log(max(level, 1e-4)));
        float comes = -lerp(0.16, 0.03, breaker.broken) * wide;
        float leaves = lerp(0.16, 0.24, breaker.broken) * wide;
        if (breaker.late < comes) continue;

        float since = max(breaker.late - leaves, 0) * sea.breaker_pause;
        float left = saturate(1 - since / (remembered * sea.breaker_pause));
        // The end of a tongue is too thin to soak the sand, and what is low stays full of water for longer.
        float soaked = smoothstep(0, 0.035, 1 - level);
        float shines = lerp(shines_below, shines_above, saturate(level));
        beach.wet = max(beach.wet, smoothstep(0, 1, left * 1.4) * soaked);
        beach.shiny = max(beach.shiny, exp(-since / shines) * left * soaked);
        if (since == 0) beach.dry = 0;
    }
    return beach;
}

/// How much of the waves of the open sea is at a place. They need water below them, and a lake makes a few of its own.
float openShare(Sea sea, CoastPoint point) {
    static const float in_lakes = 0.06;
    float depth = max(point.depth, 0) / (sea.wave_height * 1.5);
    return max(point.share, in_lakes) * (1 - exp(-depth * depth));
}
