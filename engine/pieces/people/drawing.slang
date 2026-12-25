// Characters, drawn the way the MToon description says.
import light;
import people.layout;
import seeing;

/// Who is drawn, and which part of the body.
static Cast* cast = (Cast*)frame.pieces[people_place] + thing;
static uint first_joint = numbers.x;
static uint toon_index = numbers.y;

/// How much of the sun's light a character takes.
static const float toon_sun = 0.62;

struct DollPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
};

/// The four bones that hold a point, mixed by how much each one pulls.
Bone mixedBone(Vertex vertex) {
    Bone mixed = { float4(0), float4(0), float4(0) };
    for (uint i = 0; i < 4; i++) {
        float weight = (vertex.weights >> (8 * i) & 255) / 255.0;
        if (weight == 0) continue;

        Bone joint = cast.joints[first_joint + (vertex.joints >> (8 * i) & 255)];
        mixed.x += joint.x * weight;
        mixed.y += joint.y * weight;
        mixed.z += joint.z * weight;
    }
    return mixed;
}

/// Moves one point with the face and the bones.
DollPoint posed(uint which) {
    Vertex vertex = cast.vertices[which];
    float3 position = vertex.position;
    float3 normal = vertex.normal;
    uint soft_index = which - cast.soft_first;
    if (soft_index < cast.soft_count) {
        position += cast.soft[soft_index].position;
        normal += cast.soft[soft_index].normal;
    }

    Bone bone = mixedBone(vertex);
    float4 resting = float4(position, 1);

    DollPoint output;
    output.world = float3(dot(bone.x, resting), dot(bone.y, resting), dot(bone.z, resting));
    output.normal = normalize(float3(dot(bone.x.xyz, normal), dot(bone.y.xyz, normal), dot(bone.z.xyz, normal)));
    output.uv = vertex.uv;
    output.place = mul(frame.view, float4(output.world, 1));
    return output;
}

[shader("vertex")]
DollPoint dollVertex(uint vertex : SV_VertexID) {
    return posed(vertex);
}

[shader("vertex")]
float4 dollShadowVertex(uint vertex : SV_VertexID) : SV_Position {
    return inShadowMap(posed(vertex).world);
}

/// Reads one of the character's pictures, or gives `without` if the material has none.
float4 sampled(int map, float2 uv, float4 without) {
    return map < 0 ? without : pictures[NonUniformResourceIndex(cast.picture + map)].Sample(tiled, uv);
}

/// The body again, a little thicker. Only its back sides are seen, as a line around the character.
[shader("vertex")]
DollPoint dollLineVertex(uint vertex : SV_VertexID) {
    static const uint same_width_on_screen = 2;

    Toon toon = cast.toons[toon_index];
    DollPoint output = posed(vertex);
    float width = toon.outline_width;
    float far = length(output.world - frame.eye);
    if (toon.width_map >= 0) {
        float2 uv = output.uv * toon.uv.zw + toon.uv.xy;
        width *= pictures[NonUniformResourceIndex(cast.picture + toon.width_map)].SampleLevel(tiled, uv, 0).g;
    }

    // The other mode gets thinner far away, but never thicker up close.
    if (line(toon) == same_width_on_screen) width *= 2 * frame.tan_y * far;
    else width *= saturate(6 / max(far, 0.01));

    output.world += output.normal * width;
    output.place = mul(frame.view, float4(output.world, 1));
    return output;
}

/// Places a picture on the body, and slides and turns it if the material is animated.
float2 animated(Toon toon, float2 uv) {
    uv = uv * toon.uv.zw + toon.uv.xy;
    if (any(toon.scroll != 0)) {
        float mask = sampled(toon.scroll_map, uv, float4(1)).b;
        float angle = toon.scroll.z * frame.time * mask;
        uv += toon.scroll.xy * frame.time * mask;
        uv -= 0.5;
        uv = float2(cos(angle) * uv.x - sin(angle) * uv.y, sin(angle) * uv.x + cos(angle) * uv.y) + 0.5;
    }
    return uv;
}

/// Bends the normal with a normal map, without needing stored tangents.
float3 bentNormal(float3 normal, float3 world, float2 uv, float3 from_map) {
    float3 world_dx = ddx(world);
    float3 world_dy = ddy(world);
    float2 uv_dx = ddx(uv);
    float2 uv_dy = ddy(uv);

    float3 across_y = cross(world_dy, normal);
    float3 across_x = cross(normal, world_dx);
    float3 tangent = across_y * uv_dx.x + across_x * uv_dy.x;
    float3 bitangent = across_y * uv_dx.y + across_x * uv_dy.y;
    float size = max(dot(tangent, tangent), dot(bitangent, bitangent));
    if (size < 1e-20) return normal;

    float scale = 1 / sqrt(size);
    // Pictures count downward, so green points the other way.
    return normalize(tangent * scale * from_map.x - bitangent * scale * from_map.y + normal * from_map.z);
}

/// From 0 in the shade to 1 in the light, with an edge as sharp as the material wants.
float toonLight(Toon toon, float3 normal, float2 uv) {
    float facing = dot(normal, frame.sun_direction) + toon.shift;
    if (toon.shift_map >= 0) facing += sampled(toon.shift_map, uv, float4(0)).r * toon.shift_scale;
    float edge = max(1 - toon.toony, 0.02);
    return saturate((facing + edge) / (2 * edge));
}

/// Light around the edge of the body, and a picture of a shining ball (matcap) laid over it.
float3 toonRim(Toon toon, float3 normal, float3 to_eye) {
    float3 rim = 0;
    if (toon.matcap_map >= 0) {
        float3 right = normalize(float3(to_eye.z, 0, -to_eye.x));
        float3 up = cross(to_eye, right);
        float2 on_ball = float2(dot(right, normal), -dot(up, normal)) * 0.495 + 0.5;
        rim = toon.matcap * pictures[NonUniformResourceIndex(cast.picture + toon.matcap_map)].Sample(smooth, on_ball).rgb;
    }
    rim += pow(saturate(1 - dot(normal, to_eye) + toon.rim_lift), max(toon.rim_power, 1e-5)) * toon.rim;
    return rim;
}

float4 toonColor(DollPoint input, bool front) {
    Toon toon = cast.toons[toon_index];
    float2 uv = animated(toon, input.uv);
    float4 base = toon.base * sampled(toon.base_map, uv, float4(1));
    if (see(toon) == cut_out && base.a < toon.cutoff) discard;

    float3 flat_normal = normalize(input.normal) * (front ? 1 : -1);
    float3 normal = flat_normal;
    if (toon.normal_map >= 0) {
        float3 from_map = sampled(toon.normal_map, uv, float4(0.5, 0.5, 1, 1)).xyz * 2 - 1;
        normal = bentNormal(flat_normal, input.world, uv, float3(from_map.xy * toon.bump, max(from_map.z, 0.05)));
    }
    float3 to_eye = normalize(frame.eye - input.world);
    float3 shade = toon.shade * sampled(toon.shade_map, uv, float4(1)).rgb;

    float light = toonLight(toon, normal, uv);
    if (light > 0) light *= sunlit(input.world, flat_normal, input.place.xy);

    // The sun gives the lit colour. What is left comes from the room, evened out so faces stay smooth.
    float3 even_light = (bounced(input.world, float3(0, 1, 0)) + bounced(input.world, float3(0, -1, 0))) * 0.5;
    float3 room_light = lerp(bounced(input.world, normal), even_light, toon.even);
    room_light += lamplight(input.world, flat_normal) + flashlight(input.world, flat_normal);
    float3 color = base.rgb * frame.sun_light * toon_sun * light + lerp(shade, base.rgb, 0.35 + 0.65 * light) * room_light;

    float3 all_light = frame.sun_light * toon_sun * light + room_light;
    float3 rim = toonRim(toon, normal, to_eye);
    color += rim * sampled(toon.rim_map, uv, float4(1)).rgb * lerp(float3(1), all_light, toon.rim_mix);
    color += toon.emissive * sampled(toon.emissive_map, uv, float4(1)).rgb;

    float far = length(frame.eye - input.world);
    return float4(hazy(color, -to_eye, far), base.a);
}

[shader("fragment")]
float4 dollPixel(DollPoint input, bool front : SV_IsFrontFace) : SV_Target {
    return float4(toonColor(input, front).rgb, 1);
}

[shader("fragment")]
float4 dollClearPixel(DollPoint input, bool front : SV_IsFrontFace) : SV_Target {
    return toonColor(input, front);
}

[shader("fragment")]
float4 dollLinePixel(DollPoint input) : SV_Target {
    Toon toon = cast.toons[toon_index];
    if (see(toon) == cut_out && toon.base.a * sampled(toon.base_map, animated(toon, input.uv), float4(1)).a < toon.cutoff) discard;

    float3 normal = normalize(input.normal);
    float3 light = bounced(input.world, normal)
        + frame.sun_light * toon_sun * saturate(dot(normal, frame.sun_direction)) * sunlit(input.world, normal, input.place.xy);
    return float4(toon.outline * lerp(float3(1), light, toon.outline_mix), 1);
}
