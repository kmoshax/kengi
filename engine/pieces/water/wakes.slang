// The wakes of whatever moves in water, as maps around the eye. pushes.zig answers the same for whoever swims.
__exported import frame;
__exported import water.layout;
import water.pixel;

/// Metres between two points of a map.
float spacingOf(uint map) {
    return wake_spacing_cm / 100.0 * pow(wake_growth, map);
}

/// The point of the grid in the middle of a map.
float2 middleOf(uint map) {
    static const float jump = 8;
    float step = spacingOf(map) * jump;
    return round(frame.eye.xz / step) * step;
}

struct Wake {
    float height;
    float2 slope;
    /// How much air is in the water. Much of it lies on top as foam, and a little only makes the water milky.
    float air;
};

/// How far the water goes down, and how that changes with the distance.
float2 ringAt(Sea sea, float distance, float time) {
    float place = min(distance / ring_far, 0.9999) * (ring_places - 1);
    float age = min(time / ring_long, 0.9999) * (ring_ages - 1);
    int first = int(age) * ring_places + int(place);
    float along = frac(age);
    float near = lerp(sea.rings[first], sea.rings[first + ring_places], along);
    float farther = lerp(sea.rings[first + 1], sea.rings[first + ring_places + 1], along);
    return float2(lerp(near, farther, frac(place)), (farther - near) * (ring_places - 1) / ring_far);
}

static const float gravity = 9.81;

/// Metres that the air of a push has gone to each side of its way, and how wide each of the two arms is by then.
float2 armsOf(Push push) {
    static const float sideways = 0.22;
    static const float slows_after = 3.5;
    float gone = length(push.way) * sideways * slows_after * (1 - exp(-push.age / slows_after));
    return float2(push.size * 0.7 + gone, push.size * (0.6 + 0.35 * sqrt(push.age)));
}

/// How much air of one push is at a place. The two arms last, and what the push stirred up between them is soon gone.
float airOf(Push push, float2 away) {
    if (push.air <= 0) return 0;
    static const float lasts = 6;
    static const float stirred = 0.9;
    float speed = length(push.way);
    float2 onward = speed > 0.01 ? push.way / speed : float2(1, 0);
    float2 arms = armsOf(push);
    float along = dot(away, onward) / arms.y;
    float aside = abs(away.x * onward.y - away.y * onward.x);
    float arm = (aside - arms.x) / arms.y;
    float middle = aside / (arms.x + arms.y * 0.5);

    float ends = smoothstep(air_seconds, air_seconds * 0.7, push.age);
    float in_arms = exp(-arm * arm) * exp(-push.age / lasts);
    float between = exp(-middle * middle) * (exp(-push.age / stirred) + 0.18 * exp(-push.age / lasts));
    return push.air * exp(-along * along) * (in_arms + between) * ends;
}

/// Nothing of a push is felt farther away.
float reachOf(Push push) {
    float ring = push.size * (ring_begins + ring_growth_percent / 100.0 * push.age * sqrt(gravity / push.size));
    float2 arms = armsOf(push);
    return max(ring, push.air > 0 ? arms.x + arms.y * 2.2 : 0);
}

/// The air of many pushes adds up, and is only turned into a share at the end.
void addPush(Sea sea, Push push, float2 place, inout Wake wake) {
    float2 away = place - push.place;
    float distance = length(away);
    float time = push.age * sqrt(gravity / push.size);
    if (time < ring_long) {
        float2 ring = ringAt(sea, distance / push.size, time);
        float strong = push.depth * (1 - smoothstep(0.6, 1, time / ring_long));
        wake.height -= strong * ring.x;
        wake.slope -= away / max(distance, 1e-3) * strong * ring.y / push.size;
    }
    wake.air += airOf(push, away);
}

/// The pushes that reach a tile of 8 by 8 points.
static const uint most_in_tile = 256;
groupshared uint in_tile[most_in_tile];
groupshared uint in_tile_count;

/// One point of all maps, which lie one below the other. Whole tiles work together.
void addUp(Sea sea, uint2 id, uint2 tile, uint thread) {
    uint map = id.y / wake_side;
    float spacing = spacingOf(map);
    float2 corner = middleOf(map) - spacing * wake_side / 2;
    uint2 at = uint2(id.x, id.y % wake_side);

    if (thread == 0) in_tile_count = 0;
    GroupMemoryBarrierWithGroupSync();

    float2 tile_middle = corner + (float2(tile.x, tile.y % (wake_side / 8)) * 8 + 4) * spacing;
    for (uint i = thread; i < sea.push_count; i += 64) {
        Push push = sea.pushes[i];
        // Rings that are finer than the map would only flicker in it.
        if (map > 0 && push.size < spacing * 0.8) continue;
        if (length(tile_middle - push.place) > reachOf(push) + 6 * spacing) continue;
        uint place;
        InterlockedAdd(in_tile_count, 1, place);
        if (place < most_in_tile) in_tile[place] = i;
    }
    GroupMemoryBarrierWithGroupSync();

    float2 place = corner + (float2(at) + 0.5) * spacing;
    Wake wake = { 0, float2(0), 0 };
    for (uint i = 0; i < min(in_tile_count, most_in_tile); i++) addPush(sea, sea.pushes[in_tile[i]], place, wake);

    float steep = length(wake.slope);
    float breaking = smoothstep(0.35, 0.8, steep) * 0.7;
    float air = max(1 - exp(-wake.air), breaking);
    float part = steep / (wake_steep_percent / 100.0);
    sea.wakes[map][at.y * wake_side + at.x] = packed(float4(wake.height, wake.slope / sqrt(1 + part * part), air));
}

/// The wakes at one place, from the finest map that shows it.
Wake wakeAt(Sea sea, float2 place, float depth) {
    if (sea.push_count == 0) return { 0, float2(0), 0 };

    float4 found = 0;
    float left = 1;
    for (uint map = 0; map < wake_maps; map++) {
        float2 inside = (place - middleOf(map)) / (spacingOf(map) * wake_side);
        float out = max(abs(inside.x), abs(inside.y)) * 2;
        float share = left * smoothstep(0.97, 0.85, out);
        if (share > 0) found += pictures[sea.wake_pictures[map]].SampleLevel(smooth, inside + 0.5, 0) * share;
        left -= share;
    }

    // As `wakeShare` in water.zig.
    float deep = max(depth, 0) / (wake_needs_cm / 100.0);
    float share = 1 - exp(-deep * deep);
    return { found.x * share, found.yz * share, found.w * saturate(depth / 0.1) };
}
