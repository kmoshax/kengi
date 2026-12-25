// Smoke, fire and sparks: soft shapes that always turn their flat side to the eye.
import light;
import noise;

struct PuffPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// Across it from -1 to 1, and along it in the same measure. It ends at `length`.
    float2 inside : INSIDE;
    nointerpolation float length : LENGTH;
    nointerpolation uint which : WHICH;
};

[shader("vertex")]
PuffPoint puffVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    static const float2 corners[6] = {
        float2(-1, 0), float2(1, 0), float2(1, 1),
        float2(-1, 0), float2(1, 1), float2(-1, 1),
    };
    Puff puff = frame.puffs[which];
    float2 corner = corners[vertex];
    float radius = puff.width * 0.5;

    float3 way = puff.end - puff.begin;
    float far = length(way);
    way = far > 1e-4 ? way / far : frame.up;
    float3 at = corner.y == 0 ? puff.begin : puff.end;
    float3 aside = cross(way, normalize(at - frame.eye));
    float seen_from_side = length(aside);
    aside = seen_from_side > 1e-3 ? aside / seen_from_side : frame.right;

    PuffPoint output;
    output.world = at + aside * (corner.x * radius) + way * ((corner.y * 2 - 1) * radius);
    output.place = mul(frame.view, float4(output.world, 1));
    output.length = far / radius;
    output.inside = float2(corner.x, corner.y == 0 ? -1 : output.length + 1);
    output.which = which;
    return output;
}

/// 1 in the middle and 0 at the edge. What is long comes to a point at its end, like a flame.
float softness(PuffPoint input) {
    float past_the_end = max(max(-input.inside.y, input.inside.y - input.length), 0);
    float wide = input.length > 0 ? 1 - 0.9 * saturate(input.inside.y / input.length) : 1;
    float from_middle = length(float2(input.inside.x, past_the_end)) / wide;
    float edge = saturate(1 - from_middle * from_middle);
    return edge * edge;
}

/// Light comes through smoke from everywhere, so it has no dark side.
float3 lightInside(float3 position, float2 pixel) {
    float3 room = (bounced(position, float3(0, 1, 0)) + bounced(position, float3(0, -1, 0))) * 0.5;
    return room + frame.sun_light * 0.35 * sunlit(position, float3(0, 1, 0), pixel);
}

[shader("fragment")]
float4 puffPixel(PuffPoint input) : SV_Target {
    // What shines hides only this much, and is made brighter by as much.
    static const float hidden_by_light = 0.08;

    Puff puff = frame.puffs[input.which];
    float soft = softness(input);
    if (puff.shines != 0) return float4(puff.color / hidden_by_light, soft * hidden_by_light);

    float3 from_eye = input.world - frame.eye;
    float far = length(from_eye);
    float uneven = noise(input.world * 3 / puff.width) * 0.6 + noise(input.world * 8 / puff.width) * 0.4;
    float hides = puff.thickness * saturate(soft * (0.4 + 1.6 * uneven)) * saturate(far * 2 - 0.5);
    float3 color = puff.color * lightInside(input.world, input.place.xy);
    return float4(hazy(color, from_eye / far, far), hides);
}
