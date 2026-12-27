// What lamps see. The lamps of a map and its walls never move, so each lamp looks around once and remembers how near the walls are.
__exported import frame;

/// Where a lamp remembers one of its directions.
uint sightIndex(int2 at) {
    at = clamp(at, 0, sight_size - 1);
    return at.y * sight_size + at.x;
}

/// All directions fit on a square from 0 to 1, like an octahedron that is folded open.
float2 onSquare(float3 direction) {
    direction /= abs(direction.x) + abs(direction.y) + abs(direction.z);
    float2 place = direction.xz;
    if (direction.y < 0) place = (1 - abs(place.yx)) * select(place >= 0, 1.0, -1.0);
    return place * 0.5 + 0.5;
}

float3 fromSquare(float2 place) {
    place = place * 2 - 1;
    float height = 1 - abs(place.x) - abs(place.y);
    if (height < 0) place = (1 - abs(place.yx)) * select(place >= 0, 1.0, -1.0);
    return normalize(float3(place.x, height, place.y));
}

/// How near a place is to a lamp: 1 at `nearest_sight`, and half as much twice as far away. The way is counted along the three axes. So
/// the nearness of a flat wall changes evenly across the square, and what it is between two directions is known exactly.
float nearnessOf(float3 from_lamp) {
    return min(nearest_sight / (abs(from_lamp.x) + abs(from_lamp.y) + abs(from_lamp.z)), 1);
}

/// What a lamp remembers of a patch of directions.
struct Sight {
    /// Where there is one flat wall, its nearness in the middle and how that changes from one side of the patch to the other. Then the
    /// nearness at each point of the patch is known exactly.
    bool is_flat;
    float middle;
    float2 slope;
    /// Otherwise how near the first and the last wall are.
    float nearest;
    float farthest;
};

// A sight is 32 bits. The first says whether the wall is flat.
static const uint flat = 0x80000000;
/// How often a nearness can be halved until it is nothing.
static const float most_halvings = 12;
static const float middle_steps = 0x1fff;
static const float end_steps = 0x7fff;
/// The steepest slope, as a part of the nearness in the middle.
static const float steepest = 0.5;
static const float slope_steps = 0xff;

float halvingsOf(float nearness) {
    return saturate(-log2(max(nearness, 1e-9)) / most_halvings);
}

float nearnessAfter(float halvings) {
    return halvings == 1 ? 0 : exp2(-halvings * most_halvings);
}

uint packedFlat(float middle, float2 slope) {
    uint2 leaning = uint2(round(slope / (middle * steepest) * slope_steps) + slope_steps);
    return flat | uint(round(halvingsOf(middle) * middle_steps)) << 18 | leaning.x << 9 | leaning.y;
}

uint packedWalls(float nearest, float farthest) {
    return uint(floor(halvingsOf(nearest) * end_steps)) << 15 | uint(ceil(halvingsOf(farthest) * end_steps));
}

Sight unpackedSight(uint packed) {
    Sight sight = {};
    sight.is_flat = (packed & flat) != 0;
    if (sight.is_flat) {
        sight.middle = nearnessAfter((packed >> 18 & 0x1fff) / middle_steps);
        float2 leaning = float2(packed >> 9 & 0x1ff, packed & 0x1ff) - slope_steps;
        sight.slope = leaning / slope_steps * steepest * sight.middle;
    } else {
        sight.nearest = nearnessAfter((packed >> 15 & 0x7fff) / end_steps);
        sight.farthest = nearnessAfter((packed & 0x7fff) / end_steps);
    }
    return sight;
}

/// How much of a lamp comes past the walls to a point, from 0 to 1. Without `is_exact` that is a guess.
struct Passed {
    float share;
    bool is_exact;
};

/// So far a place on a surface has to be in front of it, or the surface would hide itself. Rays know some surfaces only roughly, and sights
/// are rounded by up to 0.15 %.
float3 inFrontOf(float3 position, float3 normal, float from_lamp) {
    return position + normal * (0.02 + 0.0025 * from_lamp);
}

/// What one patch says about something so near to the lamp, at a place on the square that is counted in patches.
Passed passedPatch(Lamp lamp, int2 patch, float2 place, float own) {
    Sight sight = unpackedSight(lamp.sights[sightIndex(patch)]);
    if (sight.is_flat) return { sight.middle + dot(sight.slope, place - patch - 0.5) <= own ? 1.0 : 0.0, true };
    if (sight.nearest <= own) return { 1, true };
    if (sight.farthest > own) return { 0, true };
    return { (own - sight.farthest) / max(sight.nearest - sight.farthest, 1e-6), false };
}

/// The place has to be in front of its own surface.
Passed passedWalls(Lamp lamp, float3 position) {
    if (lamp.sights == nullptr) return { 1, false };

    float3 from_lamp = position - lamp.position;
    float2 place = onSquare(from_lamp) * sight_size;
    return passedPatch(lamp, int2(place), place, nearnessOf(from_lamp));
}

/// The same without rays for what is not exact: the four nearest patches together, so that nobody sees where one ends.
float passedWallsSoftly(Lamp lamp, float3 position) {
    if (lamp.sights == nullptr) return 1;

    float3 from_lamp = position - lamp.position;
    float own = nearnessOf(from_lamp);
    float2 place = onSquare(from_lamp) * sight_size;
    int2 first = int2(floor(place - 0.5));
    float2 inside = smoothstep(0, 1, place - 0.5 - first);

    float share = 0;
    for (int i = 0; i < 4; i++) {
        int2 offset = int2(i & 1, i >> 1);
        float2 near = lerp(1 - inside, inside, offset);
        share += passedPatch(lamp, first + offset, place, own).share * near.x * near.y;
    }
    return share;
}

/// How much of a lamp comes to something small, where a guess is good enough.
float lampSees(Lamp lamp, float3 position, float3 normal) {
    return passedWalls(lamp, inFrontOf(position, normal, distance(position, lamp.position))).share;
}
