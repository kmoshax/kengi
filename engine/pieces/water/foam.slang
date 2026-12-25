// Foam: how much of it there is, and what it looks like while it dissolves.
__exported import frame;
__exported import water.layout;
import noise;
import water.coast;

/// What one breaker leaves on the water behind it, from 0 to 1.
float foamBehind(Breaker breaker) {
    float strong = saturate(breaker.height / 0.14);
    float in_front = smoothstep(-0.05, -0.015, breaker.late);
    float late = max(breaker.late, 0);
    return breaker.broken * strong * in_front * max(exp(-late / 0.05), 0.78 * exp(-late / 0.3));
}

/// All foam of the last breakers. `beach` tells where the edge of the water was.
float breakerFoam(Sea sea, CoastPoint point, Beach beach) {
    float much = 0;
    for (int before = 0; before < 3; before++) much = max(much, foamBehind(breakerAt(sea, point, before)));
    // What is left lying on the sand bursts, and there is none where no wave has been.
    much *= lerp(1, 0.55 * smoothstep(0, 0.15, beach.wet), beach.dry);
    return max(much, beach.rim);
}

/// Foam goes with the water: up the beach with every wave, and back.
float2 carriedBy(Breaker breaker, float2 onward) {
    static const float farthest = 1.3;
    float pushed = smoothstep(-0.03, 0.2, breaker.late) * smoothstep(0.5, 0.2, breaker.late);
    return normalize(onward + 1e-6) * pushed * farthest * saturate(breaker.height / 0.3) * breaker.broken;
}

/// The part of the air in water that lies on it as foam, and how milky the rest makes the water.
float foamOf(float air) {
    // Even the thickest has holes.
    return 0.85 * smoothstep(0.1, 0.95, air);
}

/// Bubbles rise in clouds, so the milk has no even colour either.
float milkOf(float air, float2 place, float pixel_size) {
    float clouds = softNoise(place * 0.9, pixel_size * 0.9) * 0.6 + softNoise(place.yx * 2.7, pixel_size * 2.7) * 0.4;
    return 0.8 * smoothstep(0, 0.6, air * (0.3 + 1.2 * clouds));
}

struct Foam {
    /// How much of what is behind it is hidden.
    float cover;
    /// From 0, a thin skin, to 1, a thick heap of bubbles.
    float thick;
    /// From 0, between two bubbles, to 1, on one. Only seen from near.
    float bubble;
};

/// `much` is how much foam there is around a place, from 0 to 1.
Foam foamAt(Sea sea, float2 place, float much, float pixel_size) {
    if (much <= 0.004) return { 0, 0, 0 };
    static const float wide = 5.3;
    static const float narrow = 1.37;
    static const float small = 0.31;
    static const float bubbles = 0.075;
    Texture2D<float4> lace = pictures[sea.foam_picture];
    float2 turned = float2(place.x * 0.8 - place.y * 0.6, place.x * 0.6 + place.y * 0.8);

    // It gathers here and is torn there.
    float gathered = softNoise(place * 0.31, pixel_size * 0.31) * 0.65 + softNoise(turned * 1.1, pixel_size * 1.1) * 0.35;
    much *= lerp(0.35 + 1.3 * gathered, 1, much * much);

    float stays = lace.Sample(tiled, place / wide).r * 0.5 + lace.Sample(tiled, turned / narrow).r * 0.35 + lace.Sample(tiled, place.yx / small).r * 0.15;
    float left = much * 1.12 - (1 - stays);

    // Its edges are single bubbles.
    float near_enough = saturate(1.3 - pixel_size / 0.004);
    float bubble = lerp(0.5, lace.Sample(tiled, turned / bubbles).r, near_enough);
    left += (bubble - 0.5) * 0.3 * saturate(1 - left);

    // From far away there is no lace, only a lighter colour.
    float soft = 0.05 + saturate(pixel_size * 3) * 0.3;
    float thick = saturate(left / 0.5);
    return { smoothstep(-soft, soft, left) * lerp(0.3, 0.95, saturate(thick * 1.6)), thick, bubble };
}
