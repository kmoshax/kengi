// Where a bullet went into something: a dark hole, and around it a hollow where the surface came off.
import marks.look;
import noise;

/// How rough the broken stuff is there: large lumps, and grains on them.
float lumps(float2 inside, float seed) {
    return noise(float3(inside * 5, seed)) + 0.45 * noise(float3(inside * 14, seed));
}

MarkLook hole(MarkPlace place) {
    float2 inside = place.inside;
    float seed = place.seed;
    float from_middle = length(inside);
    float2 outward = inside / max(from_middle, 1e-3);

    float jagged = noise(float3(inside * 3.5, seed)) - 0.5 + 0.35 * (noise(float3(inside * 13, seed)) - 0.5);
    float edge = from_middle * (1 + jagged * 0.9);
    float hole = smoothstep(0.22, 0.15, edge);
    float broken = smoothstep(0.62, 0.57, edge);
    float crack = smoothstep(0.05, 0.01, abs(noise(float3(outward * 2.3, seed)) - 0.5)) * smoothstep(0.95, 0.55, from_middle);
    float dirt = 0.3 * smoothstep(0.95, 0.45, from_middle);
    float deep = smoothstep(0.6, 0.15, edge);

    static const float step = 0.03;
    float height = lumps(inside, seed);
    float2 rises = float2(lumps(inside + float2(step, 0), seed), lumps(inside + float2(0, step), seed)) - height;
    float3 stuff = place.color * (0.55 + 0.6 * height) * (1 - 0.65 * deep);

    MarkLook look;
    look.color = lerp(place.color * 0.12, lerp(stuff, float3(0.006), hole), broken);
    look.covered = max(max(hole, broken), max(crack * 0.7, dirt));
    look.slope = (outward * 0.7 + rises * 5) * broken * (1 - hole);
    look.open = 1 - 0.7 * deep;
    return look;
}
