// What something small and fast left in a wall: a dark hole, and around it a hollow where the surface came off.
import lit;
import noise;

struct MarkPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// From -1 to 1 in both directions.
    float2 inside : INSIDE;
    nointerpolation float3 aside : ASIDE;
    nointerpolation float3 above : ABOVE;
    nointerpolation uint which : WHICH;
};

[shader("vertex")]
MarkPoint markVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    static const float2 corners[6] = {
        float2(-1, -1), float2(1, -1), float2(1, 1),
        float2(-1, -1), float2(1, 1), float2(-1, 1),
    };
    Mark mark = frame.marks[which];
    float2 corner = corners[vertex];

    float3 level = normalize(cross(mark.away, abs(mark.away.y) > 0.9 ? float3(1, 0, 0) : float3(0, 1, 0)));
    float3 upright = cross(level, mark.away);
    float turn = hash(mark.at) * 6.283;

    MarkPoint output;
    output.aside = level * cos(turn) + upright * sin(turn);
    output.above = cross(output.aside, mark.away);
    // Far away, depth cannot tell it from the wall that it lies on.
    float in_front = 0.002 + 0.0006 * length(mark.at - frame.eye);
    output.world = mark.at + mark.away * in_front + (output.aside * corner.x + output.above * corner.y) * mark.width * 0.5;
    output.place = mul(frame.view, float4(output.world, 1));
    output.inside = corner;
    output.which = which;
    return output;
}

/// How rough the broken stuff is there: large lumps, and grains on them.
float lumps(float2 inside, float seed) {
    return noise(float3(inside * 5, seed)) + 0.45 * noise(float3(inside * 14, seed));
}

[shader("fragment")]
float4 markPixel(MarkPoint input) : SV_Target {
    Mark mark = frame.marks[input.which];
    float seed = hash(mark.at) * 90;
    float from_middle = length(input.inside);
    float2 outward = input.inside / max(from_middle, 1e-3);

    float jagged = noise(float3(input.inside * 3.5, seed)) - 0.5 + 0.35 * (noise(float3(input.inside * 13, seed)) - 0.5);
    float edge = from_middle * (1 + jagged * 0.9);
    float hole = smoothstep(0.22, 0.15, edge);
    float broken = smoothstep(0.62, 0.57, edge);
    float crack = smoothstep(0.05, 0.01, abs(noise(float3(outward * 2.3, seed)) - 0.5)) * smoothstep(0.95, 0.55, from_middle);
    float dirt = 0.3 * smoothstep(0.95, 0.45, from_middle);

    static const float step = 0.03;
    float height = lumps(input.inside, seed);
    float2 slope = float2(lumps(input.inside + float2(step, 0), seed), lumps(input.inside + float2(0, step), seed)) - height;
    float2 lean = (outward * 0.7 + slope * 5) * broken * (1 - hole);
    float3 normal = normalize(mark.away - input.aside * lean.x - input.above * lean.y);

    float deep = smoothstep(0.6, 0.15, edge);
    float3 stuff = mark.color * (0.55 + 0.6 * height) * (1 - 0.65 * deep);
    float3 color = lerp(mark.color * 0.12, lerp(stuff, float3(0.006), hole), broken);
    Surface surface = { color, 0.95, 0, 0 };

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    float3 seen = lit(input.world, mark.away, normal, to_eye, surface, input.place.xy, 1 - 0.7 * deep);
    return float4(hazy(seen, -to_eye, far), max(max(hole, broken), max(crack * 0.7, dirt)));
}
