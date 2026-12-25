// Foam: how much of it there is, and the lace that it dissolves into.
__exported import frame;
__exported import water.layout;
import noise;
import water.coast;

/// What breakers leave behind, from 0 to 1. `film` is how deep the water is here at this moment, in metres.
float breakerFoam(Breaker breaker, float film) {
    float late = breaker.late;
    float in_front = smoothstep(-0.04, -0.012, late);
    float behind = max(exp(-max(late, 0) / 0.035), 0.72 * exp(-max(late, 0) / 0.17));
    float strong = saturate(breaker.height / 0.16);
    float edge = exp(-max(film, 0) / 0.02) * smoothstep(0.45, 0.1, late) * 0.6;
    return breaker.broken * strong * in_front * max(behind, edge);
}

/// Moves with the water: up the beach with every wave, and back.
float2 carriedBy(Breaker breaker, float2 onward) {
    static const float farthest = 1.6;
    float pushed = smoothstep(-0.03, 0.2, breaker.late) * smoothstep(0.62, 0.2, breaker.late);
    return normalize(onward + 1e-6) * pushed * farthest * saturate(breaker.height / 0.3) * breaker.broken;
}

/// How much of one pixel is white. `much` is how much foam there is around it.
float foamAt(Sea sea, float2 place, float much, float pixel_size) {
    if (much <= 0.004) return 0;
    // It gathers here and is torn there.
    much *= 0.35 + 1.1 * softNoise(place * 0.45, pixel_size * 0.45);
    static const float wide = 2.3;
    static const float narrow = 0.61;
    Texture2D<float4> lace = pictures[sea.foam_picture];
    float2 turned = float2(place.x * 0.8 - place.y * 0.6, place.x * 0.6 + place.y * 0.8);
    float large = lace.Sample(tiled, place / wide).r;
    float small = lace.Sample(tiled, turned / narrow).r;

    // From far away there is no lace, only a lighter colour.
    float soft = 0.12 + saturate(pixel_size * 4) * 0.4;
    float left = large * 0.7 + small * 0.3;
    return smoothstep(1 - much - soft, 1 - much + soft, left) * saturate(much * 4);
}
