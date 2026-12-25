// What lamps see. The lamps of a map and its walls never move, so each lamp looks around once and remembers how far it sees.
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

/// How many metres it sees there. What is farther away than its light goes does not matter.
float sightAt(Lamp lamp, int2 at) {
    static const float endless = 1e9;
    uint index = sightIndex(at);
    uint steps = lamp.sights[index / 4] >> (index % 4 * 8) & 255;
    return steps == 255 ? endless : steps / 255.0 * lamp.reach;
}

/// How much of a lamp comes past the walls to a point, from 0 to 1.
float lampSees(Lamp lamp, float3 position, float3 normal) {
    if (lamp.sights == nullptr) return 1;

    // A direction stands for a small patch of wall. Stay in front of the patch, or the wall hides itself.
    static const float patch_size = 5.3 / sight_size;
    float3 from_lamp = position - lamp.position;
    from_lamp += normal * (0.02 + length(from_lamp) * patch_size);
    float far = length(from_lamp);

    float2 place = onSquare(from_lamp / far) * sight_size - 0.5;
    int2 first = int2(floor(place));
    float2 between = place - first;
    float4 sees;
    for (int i = 0; i < 4; i++) sees[i] = sightAt(lamp, first + int2(i & 1, i >> 1)) < far ? 0 : 1;
    return lerp(lerp(sees.x, sees.y, between.x), lerp(sees.z, sees.w, between.x), between.y);
}
