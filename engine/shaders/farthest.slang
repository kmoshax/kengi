// How far away the farthest thing is in each part of a picture, in levels that get coarser. Whatever lies behind that cannot be seen, and
// a few numbers are enough to know it (Ned Greene, Michael Kass and Gavin Miller, "Hierarchical Z-Buffer Visibility", 1993).
__exported import frame;

/// Two pictures take turns, so that one can be asked while the other is made.
static uint farthest_now = (frame.tick & 1) * farthest_numbers;
static uint farthest_before = farthest_numbers - farthest_now;

int2 partsIn(int level) {
    return int2(farthest_wide, farthest_high) >> level;
}

/// All finer levels come before.
uint placeOf(int2 part, int level) {
    uint finest = farthest_wide * farthest_high;
    uint before = (finest * 4 - (finest * 4 >> 2 * level)) / 3;
    return before + part.y * partsIn(level).x + part.x;
}

/// From end to end on the screen, of a ball that is `aside` and `far` from the eye (Michael Mara and Morgan McGuire, "2D Polyhedral Bounds
/// of a Clipped, Perspective-Projected 3D Sphere", 2013). `wide` is where 1 metre aside lies at a distance of 1 metre.
float2 endsOf(float aside, float far, float radius, float wide) {
    aside /= wide;
    float edge = sqrt(aside * aside + far * far - radius * radius);
    float low = (aside * edge - far * radius) / (far * edge + aside * radius);
    float high = (aside * edge + far * radius) / (far * edge - aside * radius);
    return float2(low, high) * wide;
}

/// Whether nothing of a ball can be seen in the picture that `look` leads to, and whose numbers begin at `first`.
bool isHidden(float3 middle, float radius, float4x4 look, uint first) {
    float4 place = mul(look, float4(middle, 1));
    float nearest = place.w - radius;
    if (nearest <= picture_begins) return false;

    float2 across = endsOf(place.x, place.w, radius, length(look[0].xyz));
    float2 down = endsOf(place.y, place.w, radius, length(look[1].xyz));
    float2 margin = 2 / float2(frame.drawn);
    float2 low = float2(across.x, down.x) * 0.5 + 0.5 - margin;
    float2 high = float2(across.y, down.y) * 0.5 + 0.5 + margin;
    if (any(high < 0) || any(low > 1)) return false;

    int2 parts = partsIn(0);
    int2 from = clamp(int2(floor(low * parts)), 0, parts - 1);
    int2 to = clamp(int2(floor(high * parts)), 0, parts - 1);
    int size = max(to.x - from.x, to.y - from.y);
    int level = min(size == 0 ? 0 : firstbithigh(size) + 1, farthest_levels - 1);

    float farthest = 1;
    for (int y = from.y >> level; y <= to.y >> level; y++) {
        for (int x = from.x >> level; x <= to.x >> level; x++) farthest = min(farthest, frame.farthest[first + placeOf(int2(x, y), level)]);
    }
    return picture_begins / nearest < farthest;
}
