// What something small and fast left in a wall: a dark hole, and around it a hollow where the surface came off.
import noise;
import seen;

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

[shader("fragment")]
Stain markPixel(MarkPoint input) {
    Mark mark = frame.marks[input.which];
    float jagged = noise(float3(input.inside * 3.5, hash(mark.at) * 90)) - 0.5;
    float from_middle = length(input.inside);
    float edge = from_middle + jagged * 0.7 * from_middle;
    float hole = smoothstep(0.30, 0.18, edge);
    float hollow = smoothstep(0.85, 0.60, edge);

    float3 outward = (input.aside * input.inside.x + input.above * input.inside.y) / max(from_middle, 1e-3);
    float3 normal = normalize(mark.away - outward * 0.9 * hollow * (1 - hole));
    float3 color = lerp(float3(0.34, 0.30, 0.25), float3(0.006), hole);
    return stainOf(color, normal, 1 - 0.8 * hole, max(hole, hollow * 0.8));
}
