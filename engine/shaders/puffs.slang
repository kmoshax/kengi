// Smoke, fire and sparks: soft shapes that always turn their flat side to the eye.
import light;
import noise;

struct PuffPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// Across it from -1 to 1, and along it in the same measure. It ends at `length`.
    float2 inside : INSIDE;
    /// The light around it, as a probe near this corner would know it.
    float4 all : ALL;
    float4 side[3] : SIDE;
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

    PuffPoint output = {};
    output.world = at + aside * (corner.x * radius) + way * ((corner.y * 2 - 1) * radius);
    output.place = mul(frame.view, float4(output.world, 1));
    output.length = far / radius;
    output.inside = float2(corner.x, corner.y == 0 ? -1 : output.length + 1);
    output.which = which;
    if (puff.kind == smoke) {
        // A corner is often inside a wall, so it looks around from halfway to the middle.
        Probe around = probeBeside(lerp(output.world, (puff.begin + puff.end) * 0.5, 0.5), 0);
        output.all = around.all;
        output.side = around.side;
    }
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

/// Smoke is a ball with a rough skin. Much of the light goes on inside it, so its dark side is never black.
float3 lightInside(PuffPoint input, float3 outward) {
    static const float goes_on = 0.45;

    Probe around = { input.all, input.side };
    float3 everywhere = (lightOfProbe(around, float3(0, 1, 0)) + lightOfProbe(around, float3(0, -1, 0))) * 0.5;
    float3 room = lerp(lightOfProbe(around, outward), everywhere, goes_on);
    float towards_sun = lerp(saturate(dot(outward, frame.sun_direction) * 0.6 + 0.4), 1, goes_on * 0.5);
    return room + frame.sun_light * 0.5 * towards_sun * sunlit(input.world, float3(0, 1, 0), input.place.xy);
}

/// Which way the ball looks at this place, with the bumps that its noise makes.
float3 outwardOf(PuffPoint input, float3 to_eye, float uneven) {
    float2 flat_way = input.inside * float2(1, input.length > 0 ? 0 : 1);
    float3 upward = cross(to_eye, frame.right);
    float3 aside = cross(upward, to_eye);
    float towards_eye = sqrt(saturate(1 - dot(flat_way, flat_way))) + 0.15;
    return normalize(aside * flat_way.x + upward * flat_way.y + to_eye * towards_eye * (0.4 + uneven));
}

/// How hot it is there, from 0 to 1. It swells a little after its beginning, and its edge is torn.
float heatOf(PuffPoint input, float width) {
    float along = saturate((input.inside.y + 1) / (input.length + 2));
    float wide = 0.35 + 0.65 * sin(3.14159 * pow(along, 0.7));
    float around = input.inside.x / wide;
    float ends = saturate(along * 5) * saturate((1 - along) * 2.5);

    float3 moved = input.world + frame.time * float3(7, 11, 5);
    float torn = noise(moved * 4 / width) * 0.6 + noise(moved * 11 / width) * 0.4;
    return saturate((1 - around * around) * ends * 1.5 - torn * 0.9);
}

[shader("fragment")]
float4 puffPixel(PuffPoint input) : SV_Target {
    // What shines hides only this much, and is made brighter by as much.
    static const float hidden_by_light = 0.08;

    Puff puff = frame.puffs[input.which];
    float soft = softness(input);
    if (puff.kind == glow) return float4(puff.color / hidden_by_light, soft * hidden_by_light);
    if (puff.kind == flame) {
        float heat = heatOf(input, puff.width);
        float3 cooled = puff.color * lerp(float3(0.5, 0.2, 0.08), 1, heat);
        return float4(cooled * heat / hidden_by_light, smoothstep(0, 0.35, heat) * hidden_by_light);
    }

    float3 from_eye = input.world - frame.eye;
    float far = length(from_eye);
    float uneven = noise(input.world * 3 / puff.width) * 0.6 + noise(input.world * 8 / puff.width) * 0.4;
    // Thin places open first, so that it comes apart in shreds instead of fading like a spot.
    float left = saturate((soft * 1.5 + uneven - 0.75) * 1.6);
    float hides = puff.thickness * left * saturate(far * 2 - 0.5);
    // Most of a puff is so thin that nobody would see how it is lit.
    if (hides < 0.002) discard;

    float3 color = puff.color * lightInside(input, outwardOf(input, -from_eye / far, uneven));
    return float4(hazy(color, from_eye / far, far), hides);
}
