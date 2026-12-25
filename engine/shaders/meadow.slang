// Grass from so far away that no blade can be told from another. The ground is coloured like this, and so is what grows on it.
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
