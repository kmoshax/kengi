// What rain and snow reach. Roofs hold them back as they hold back the light, so there are shadow maps seen from where both come.
import noise;
__exported import shadows;

static const int no_roof_map = -1;

/// The finest map of the roofs that holds a point.
int roofMapOf(float3 position) {
    for (int map = shadow_maps; map < shadow_maps + roof_maps; map++) {
        float3 place = placeInShadowMap(map, position);
        if (max(abs(place.x), abs(place.y)) < 0.98) return map;
    }
    return no_roof_map;
}

float roofTexel(int map) {
    return 2 * finest_roof * pow(float(roof_growth), map - shadow_maps) * frame.shadow_texel;
}

/// Whether nothing is above something small in the air. Beyond all maps nobody can see that.
bool isUnderOpenSky(float3 position) {
    int map = roofMapOf(position);
    if (map == no_roof_map) return true;

    float3 place = placeInShadowMap(map, position);
    return lightAtTexel(map, (place.xy * 0.5 + 0.5) / frame.shadow_texel - 0.5, place.z) > 0.5;
}

/// How much of what falls reaches a surface, from 0 to 1. The wind carries some of it under every edge, and less the further it is.
float openToSky(float3 position, float3 normal) {
    int map = roofMapOf(position);
    if (map == no_roof_map) return 1;

    static const float strays = 0.55;
    static const int looks = 4;
    float3 in_front = position + normal * max(roofTexel(map) * 1.5, 0.04);
    if (normal.y < 0.5) return softLightAt(map, placeInShadowMap(map, in_front));

    float2 torn = 0.2 * (float2(noise(position * 5.3), noise(position * 5.3 + 31)) - 0.5);
    float open = 0;
    for (int look = 0; look < looks; look++) {
        float angle = (look + 0.3) * 6.283 / looks;
        float2 stray = float2(cos(angle), sin(angle)) * strays * (look + 1) / looks + torn;
        float3 along = float3(stray.x, 0, stray.y);
        along -= normal * dot(along, normal);
        open += softLightAt(map, placeInShadowMap(map, in_front + along));
    }
    return open / looks;
}

/// How the ground lies around a place, as the maps of the roofs show it from above.
struct Lie {
    /// How much lower it is than what is around it, in metres.
    float hollow = 0;
    /// How much it rises on each metre.
    float steepness = 0;
};

Lie lieOf(float3 position) {
    static const float around = 0.9;
    static const float2 ways[2] = { float2(around, 0), float2(0, around) };

    Lie lie = {};
    Optional<float3> here = whereItLands(position);
    if (!here.hasValue || abs(here.value.y - position.y) > 0.5) return lie;

    float2 rises = 0;
    for (int i = 0; i < 2; i++) {
        float3 way = float3(ways[i].x, 0, ways[i].y);
        float ahead = groundAbove(here.value, way);
        float behind = groundAbove(here.value, -way);
        lie.hollow += (ahead + behind) / 4;
        rises[i] = (ahead - behind) / (2 * around);
    }
    lie.steepness = length(rises);
    return lie;
}

/// How much higher than here the ground is beside it. What is much higher or lower is another thing that stands there, and not the ground.
float groundAbove(float3 here, float3 way) {
    static const float highest = 0.12;
    Optional<float3> lands = whereItLands(here + way);
    float above = lands.hasValue ? lands.value.y - here.y : 0;
    return above * saturate(2 - abs(above) / highest);
}

/// Where something that falls through `position` ends. Nothing when the maps know of nothing there.
Optional<float3> whereItLands(float3 position) {
    int map = roofMapOf(position);
    if (map == no_roof_map) return none;

    float3 place = placeInShadowMap(map, position);
    int side = int(1 / frame.shadow_texel + 0.5);
    int2 texel = int2((place.xy * 0.5 + 0.5) * side);
    float met = textures[shadow_map].Load(int3(texel.x + map * side, texel.y, 0)).r;
    if (met >= 1) return none;
    return position + frame.weather.toward_sky * ((place.z - met) * 2 * shadow_depth);
}
