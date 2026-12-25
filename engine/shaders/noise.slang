// Uneven numbers that are the same every time.
import frame;

float hash(float3 position) {
    position = frac(position * 0.3183099 + 0.1);
    position *= 17;
    return frac(position.x * position.y * position.z * (position.x + position.y + position.z));
}

float noise(float3 position) {
    float3 cell = floor(position);
    float3 blend = frac(position);
    blend = blend * blend * (3 - 2 * blend);

    float front_low = lerp(hash(cell), hash(cell + float3(1, 0, 0)), blend.x);
    float front_high = lerp(hash(cell + float3(0, 1, 0)), hash(cell + float3(1, 1, 0)), blend.x);
    float front = lerp(front_low, front_high, blend.y);

    float back_low = lerp(hash(cell + float3(0, 0, 1)), hash(cell + float3(1, 0, 1)), blend.x);
    float back_high = lerp(hash(cell + float3(0, 1, 1)), hash(cell + float3(1, 1, 1)), blend.x);
    float back = lerp(back_low, back_high, blend.y);

    return lerp(front, back, blend.z);
}

/// Several sizes of noise at once, from the picture the engine makes when it starts. Sizes too small for this
/// pixel are left out, so nothing flickers far away.
float softNoise(float2 position, float pixel_size) {
    // The picture repeats after this many units.
    static const float period = 64;

    float level = log2(max(pixel_size * 16, 1e-6));
    float big = pictures[0].SampleLevel(tiled, position / period, level).r;
    float small = pictures[0].SampleLevel(tiled, position * 8.3 / period + 0.37, level + 3.05).r;
    // Averaging makes noise flat, so give it back the range it had.
    return saturate((big * 0.82 + small * 0.18 - 0.5) * 1.25 + 0.5);
}
