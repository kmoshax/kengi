// What a grenade leaves on the ground: a shallow bowl of torn earth, and soot that was thrown outward from it in streaks.
import marks.look;
import noise;

/// How high the torn ground is there.
float torn(float2 inside, float seed) {
    inside += seed;
    return noise(float3(inside * 9, seed)) + 0.5 * noise(float3(inside * 24, seed)) + 0.25 * noise(float3(inside * 60, seed));
}

MarkLook burn(MarkPlace place) {
    float2 inside = place.inside;
    float seed = place.seed;
    float from_middle = length(inside);
    float2 outward = inside / max(from_middle, 1e-3);

    // The same all along a streak, so that they go outward.
    float streak = 0.65 * noise(float3(outward * 5, seed)) + 0.35 * noise(float3(outward * 15, seed));
    float grain = noise(float3(inside * 30, seed));
    float reach = 0.4 + 0.75 * streak * streak + 0.15 * streak;
    float soot = smoothstep(reach, reach * 0.35, from_middle) * (0.8 + 0.3 * grain);

    float edge = from_middle * (0.75 + 0.6 * noise(float3(inside * 4 + seed, seed)));
    float bowl = smoothstep(0.34, 0.2, edge);
    float rim = bowl * smoothstep(0.08, 0.26, edge);

    static const float step = 0.012;
    float height = torn(inside, seed);
    float2 rises = float2(torn(inside + float2(step, 0), seed), torn(inside + float2(0, step), seed)) - height;

    MarkLook look;
    look.color = lerp(float3(0.012, 0.011, 0.010), place.color * (0.35 + 0.6 * height), bowl * (0.25 + 0.6 * rim));
    look.covered = saturate(max(soot * 0.93, bowl));
    look.slope = (outward * 0.55 * rim + rises * 4) * bowl;
    look.open = 1 - 0.45 * bowl * (1 - rim);
    return look;
}
