// Characters, drawn the way the MToon description says.

struct DollPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
};
/// Moves one point with the face and the bones.
DollPoint posed(uint which) {
    Vertex v = cast.vertices[which];
    float3 p = v.position, n = v.normal;
    uint soft = which - cast.soft_first;
    if (soft < cast.soft_count) { p += cast.soft[soft].position; n += cast.soft[soft].normal; }
    Bone b = { float4(0), float4(0), float4(0) };
    for (uint i = 0; i < 4; i++) {
        float w = (v.weights >> (8 * i) & 255) / 255.0;
        if (w == 0) continue;
        Bone j = cast.joints[first_joint + (v.joints >> (8 * i) & 255)];
        b.x += j.x * w; b.y += j.y * w; b.z += j.z * w;
    }
    DollPoint o;
    float4 at = float4(p, 1);
    o.world = float3(dot(b.x, at), dot(b.y, at), dot(b.z, at));
    o.normal = normalize(float3(dot(b.x.xyz, n), dot(b.y.xyz, n), dot(b.z.xyz, n)));
    o.uv = v.uv;
    o.place = mul(frame.view, float4(o.world, 1));
    return o;
}
[shader("vertex")]
DollPoint dollVertex(uint vertex : SV_VertexID) { return posed(vertex); }
[shader("vertex")]
float4 dollShadowVertex(uint vertex : SV_VertexID) : SV_Position { return mul(frame.sun, float4(posed(vertex).world, 1)); }

float4 sampled(int map, float2 uv, float4 without) { return map < 0 ? without : pictures[NonUniformResourceIndex(cast.picture + map)].Sample(tiled, uv); }

[shader("vertex")]
DollPoint dollLineVertex(uint vertex : SV_VertexID) {
    Toon t = cast.toons[toon_index];
    DollPoint o = posed(vertex);
    float width = t.outline_width, far = length(o.world - frame.eye);
    if (t.width_map >= 0) width *= pictures[NonUniformResourceIndex(cast.picture + t.width_map)].SampleLevel(tiled, o.uv * t.uv.zw + t.uv.xy, 0).g;
    // Mode 2 keeps the same width on the screen. The other gets thinner far away, but never thicker up close.
    if ((t.mode >> 5) == 2) width *= 2 * frame.tan_y * far;
    else width *= saturate(6 / max(far, 0.01));
    o.world += o.normal * width;
    o.place = mul(frame.view, float4(o.world, 1));
    return o;
}

float2 moved(Toon t, float2 uv) {
    uv = uv * t.uv.zw + t.uv.xy;
    if (any(t.scroll != 0)) {
        float mask = sampled(t.scroll_map, uv, float4(1)).b, a = t.scroll.z * frame.time * mask;
        uv += t.scroll.xy * frame.time * mask;
        uv -= 0.5;
        uv = float2(cos(a) * uv.x - sin(a) * uv.y, sin(a) * uv.x + cos(a) * uv.y) + 0.5;
    }
    return uv;
}
/// Bends the normal with a normal map, without needing stored tangents.
float3 mapped(float3 n, float3 world, float2 uv, float3 m) {
    float3 dx = ddx(world), dy = ddy(world);
    float2 ux = ddx(uv), uy = ddy(uv);
    float3 a = cross(dy, n), b = cross(n, dx);
    float3 t = a * ux.x + b * uy.x, s = a * ux.y + b * uy.y;
    float size = max(dot(t, t), dot(s, s));
    if (size < 1e-20) return n;
    size = 1 / sqrt(size);
    // Pictures count downward, so green points the other way.
    return normalize(t * size * m.x - s * size * m.y + n * m.z);
}

float4 toonColor(DollPoint p, bool front) {
    Toon t = cast.toons[toon_index];
    float2 uv = moved(t, p.uv);
    float4 base = t.base * sampled(t.base_map, uv, float4(1));
    if ((t.mode & 3) == 1 && base.a < t.cutoff) discard;
    float3 flat = normalize(p.normal) * (front ? 1 : -1), n = flat;
    if (t.normal_map >= 0) {
        float3 m = sampled(t.normal_map, uv, float4(0.5, 0.5, 1, 1)).xyz * 2 - 1;
        n = mapped(flat, p.world, uv, float3(m.xy * t.bump, max(m.z, 0.05)));
    }
    float3 v = normalize(frame.eye - p.world);
    float3 shade = t.shade * sampled(t.shade_map, uv, float4(1)).rgb;

    float facing = dot(n, frame.sun_direction) + t.shift;
    if (t.shift_map >= 0) facing += sampled(t.shift_map, uv, float4(0)).r * t.shift_scale;
    float edge = max(1 - t.toony, 0.02);
    float light = saturate((facing + edge) / (2 * edge));
    if (light > 0) light *= sunlit(p.world, flat, p.place.xy);
    // The sun gives the lit colour. What is left comes from the room, evened out so faces stay smooth.
    float3 around = lerp(bounced(p.world, n), (bounced(p.world, float3(0, 1, 0)) + bounced(p.world, float3(0, -1, 0))) * 0.5, t.even);
    around += lamplight(p.world, flat, v, 1);
    float3 c = base.rgb * frame.sun_light * 0.62 * light + lerp(shade, base.rgb, 0.35 + 0.65 * light) * around;

    float3 lighting = frame.sun_light * 0.62 * light + around, rim = 0;
    if (t.matcap_map >= 0) {
        float3 x = normalize(float3(v.z, 0, -v.x)), y = cross(v, x);
        rim = t.matcap * pictures[NonUniformResourceIndex(cast.picture + t.matcap_map)].Sample(smooth, float2(dot(x, n), -dot(y, n)) * 0.495 + 0.5).rgb;
    }
    rim += pow(saturate(1 - dot(n, v) + t.rim_lift), max(t.rim_power, 1e-5)) * t.rim;
    c += rim * sampled(t.rim_map, uv, float4(1)).rgb * lerp(float3(1), lighting, t.rim_mix);
    c += t.emissive * sampled(t.emissive_map, uv, float4(1)).rgb;
    float far = length(frame.eye - p.world);
    return float4(hazy(c, -v, far), base.a);
}
[shader("fragment")]
float4 dollPixel(DollPoint p, bool front : SV_IsFrontFace) : SV_Target { return float4(toonColor(p, front).rgb, 1); }
[shader("fragment")]
float4 dollClearPixel(DollPoint p, bool front : SV_IsFrontFace) : SV_Target { return toonColor(p, front); }
[shader("fragment")]
float4 dollLinePixel(DollPoint p) : SV_Target {
    Toon t = cast.toons[toon_index];
    if ((t.mode & 3) == 1 && t.base.a * sampled(t.base_map, moved(t, p.uv), float4(1)).a < t.cutoff) discard;
    float3 n = normalize(p.normal);
    float3 lit = bounced(p.world, n) + frame.sun_light * 0.62 * saturate(dot(n, frame.sun_direction)) * sunlit(p.world, n, p.place.xy);
    return float4(t.outline * lerp(float3(1), lit, t.outline_mix), 1);
}
