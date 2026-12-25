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

/// What is seen of the ground where grass grows on it. Near the eye it is what lies dark between the blades, and far away the grass itself.
float3 underGrass(float3 tint, float2 place, float far, float pixel_size) {
    float3 grass = meadowColor(tint, place, pixel_size);
    float3 between = tint * 0.25 + float3(0.012, 0.009, 0.005);
    return frame.blades_end > 0 ? lerp(between, grass, smoothstep(0.35, 0.95, far / frame.blades_end)) : grass;
}
