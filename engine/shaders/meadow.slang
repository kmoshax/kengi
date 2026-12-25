// Grass from so far away that no blade can be told from another. The ground is coloured like this, and so is what grows on it.
__exported import frame;
import noise;

/// No meadow is the same green everywhere.
float3 meadowColor(float3 tint, float2 place, float pixel_size) {
    float wide = softNoise(place * 0.011 + 11, pixel_size * 0.011);
    float middle = softNoise(place * 0.06 + 5, pixel_size * 0.06);
    float small = softNoise(place * 0.45, pixel_size * 0.45);

    float3 color = tint * lerp(float3(0.80, 0.94, 0.95), float3(1.28, 1.08, 0.85), wide);
    color *= lerp(float3(0.82, 0.90, 0.86), float3(1.18, 1.10, 1.02), middle);
    return color * (0.8 + 0.4 * small);
}

/// How open to the sky it is down between the blades.
static const float open_between = 0.15;

/// How much of the sun comes down between the blades, from 0 to 1 `deep` in grass that is `around` metres high. Neighbours lie in the same spots of light.
float sunBetween(float3 position, float deep, float around) {
    float3 sun = frame.sun_direction;
    float2 enters = position.xz + sun.xz / max(sun.y, 0.15) * deep * around;
    float gaps = softNoise(enters * 9, 0.03) * 0.6 + softNoise(enters * 31, 0.1) * 0.4;
    float slanted = min(1 / max(sun.y, 0.25), 1.6);
    return smoothstep(0, 0.45, gaps - 0.5 * deep * slanted) * lerp(1, 0.6, deep);
}

/// What is seen of the ground where grass grows on it.
struct UnderGrass {
    float3 color;
    float open;
    float sun;
};

/// Near the eye it is what lies dark between the blades, and far away the grass itself.
UnderGrass underGrass(float3 tint, float3 place, float far, float pixel_size) {
    static const float usual_height = 0.3;
    // Tufts, and the shade between them.
    float tufts = softNoise(place.xz * 1.1 + 3, pixel_size * 1.1) * 0.6 + softNoise(place.xz * 0.23 + 9, pixel_size * 0.23) * 0.4;
    float3 grass = meadowColor(tint, place.xz, pixel_size) * lerp(0.45, 1.25, tufts);
    if (frame.blades_end == 0) return { grass, 1, 1 };

    // Old blades and soil, and all the blades that are left out so far away: those get more light than what lies on the ground.
    static const float open_low = 0.5;
    static const float sun_low = 0.45;
    float3 between = (tint * 0.25 + float3(0.012, 0.009, 0.005)) * (0.4 + 1.2 * softNoise(place.xz * 7, pixel_size * 7));
    float is_grass = smoothstep(0.35, 0.95, far / frame.blades_end);
    float sun = is_grass < 1 ? lerp(sun_low, 1, sunBetween(place, 1, usual_height)) : 1;
    return { lerp(between, grass, is_grass), lerp(open_low, 1, is_grass), lerp(sun, 1, is_grass) };
}
