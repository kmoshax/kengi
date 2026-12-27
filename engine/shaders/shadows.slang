// The shadow maps of the sun or the moon, and those of the rain. They lie side by side in one picture, and each reaches farther than the
// one before it.
import front;
import spline;
__exported import frame;

/// Where a point is in the finest map that holds it.
struct InShadowMap {
    int map;
    /// From -1 to 1 across the map, and how far it is from the light.
    float3 place;
    /// How near the edge of the map is, from 0 to 1. Above 1 the point is outside of all maps.
    float edge;
};

float3 placeInShadowMap(int map, float3 position) {
    return mul(frame.suns[map], float4(position, 1)).xyz;
}

InShadowMap finestShadowMap(float3 position) {
    InShadowMap found;
    for (found.map = 0; found.map < shadow_maps; found.map++) {
        found.place = placeInShadowMap(found.map, position);
        found.edge = max(abs(found.place.x), abs(found.place.y));
        if (found.edge < 1) break;
    }
    return found;
}

/// Metres from one texel of a map to the next.
float shadowTexel(int map) {
    return 2 * finest_shadow * pow(float(shadow_growth), map) * frame.shadow_texel;
}

/// The share of the four nearest texels that let the light through. `texel` is counted from the middle of the first one.
float lightAtTexel(int map, float2 texel, float depth) {
    float2 uv = (texel + 0.5) * frame.shadow_texel;
    uv.x = (uv.x + map) / all_maps;
    return textures[shadow_map].SampleCmpLevelZero(compare, uv, depth);
}

/// The same for the texels around a place, so the edges of shadows are soft.
float softLightAt(int map, float3 place) {
    float2 texel = (place.xy * 0.5 + 0.5) / frame.shadow_texel - 0.5;
    ThreeReads across = softReadsAt(texel.x);
    ThreeReads down = softReadsAt(texel.y);

    float light = 0;
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            light += lightAtTexel(map, float2(across.at[x], down.at[y]), place.z) * across.weight[x] * down.weight[y];
        }
    }
    return light;
}

/// A little in front of a surface, or it shades itself.
float3 beforeSurface(float3 position, float3 normal, int map) {
    return position + normal * shadowTexel(map) * 1.5;
}

/// The same for a place that seems so far ahead because it is drawn in front of everything. Only what is there as well shades it.
float unshadedInFront(float3 position, float3 normal, float ahead) {
    float3 really = frame.eye + (position - frame.eye) * (reallyFar(ahead) / ahead);
    float texel = 2 * front_reach * frame.shadow_texel;
    float3 place = placeInShadowMap(front_map, really + normal * texel * 1.5);
    bool is_outside = max(abs(place.x), abs(place.y)) > 0.98;
    return is_outside ? 1 : softLightAt(front_map, place);
}

/// How much light reaches a surface past everything that throws a shadow, from 0 to 1.
float unshaded(float3 position, float3 normal) {
    float ahead = dot(position - frame.eye, frame.forward);
    bool is_in_front = ahead > 0 && ahead <= front_ends;
    float light = unshadedInWorld(position, normal);
    return is_in_front && light > 0 ? light * unshadedInFront(position, normal, ahead) : light;
}

float unshadedInWorld(float3 position, float3 normal) {
    // From here on the next map takes over, little by little.
    static const float border = 0.85;

    InShadowMap here = finestShadowMap(position);
    if (here.map == shadow_maps) return 1;

    float light = softLightAt(here.map, placeInShadowMap(here.map, beforeSurface(position, normal, here.map)));
    if (here.edge < border) return light;

    int next = here.map + 1;
    float farther = next == shadow_maps ? 1 : softLightAt(next, placeInShadowMap(next, beforeSurface(position, normal, next)));
    return lerp(light, farther, saturate((here.edge - border) / (0.98 - border)));
}
