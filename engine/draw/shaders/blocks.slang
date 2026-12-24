// A world of blocks, its water and glass.

struct LandPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    nointerpolation uint which : WHICH;
};
static const float2 land_quad[6] = { float2(0,0), float2(1,0), float2(1,1), float2(0,0), float2(1,1), float2(0,1) };
float3 landPoint(uint vertex, out float3 n) {
    Face f = frame.faces[vertex / 6];
    if ((f.place >> 24) == 7) {
        // The sea around the world: before and behind it, then at its sides.
        uint which = f.place & 255;
        float2 half = float2(frame.size.xz) / 2, far = 1500, low = -far, high = far;
        if (which == 0) high.y = -half.y;
        if (which == 1) low.y = half.y;
        if (which >= 2) { low.y = -half.y; high.y = half.y; }
        if (which == 2) high.x = -half.x;
        if (which == 3) low.x = half.x;
        float2 at = lerp(low, high, land_quad[vertex % 6]);
        n = float3(0, 1, 0);
        return float3(at.x, (f.place >> 8 & 255) + 0.87, at.y);
    }
    uint axis = (f.place >> 24) / 2, up = (f.place >> 24) % 2;
    float2 q = land_quad[vertex % 6];
    float3 p = float3(f.place & 255, f.place >> 8 & 255, f.place >> 16 & 255);
    p[axis] += up == 0 ? 1 : 0;
    p[(axis + 1) % 3] += q.x;
    p[(axis + 2) % 3] += q.y;
    n = 0; n[axis] = up == 0 ? 1 : -1;
    if ((f.place >> 24) == 2 && frame.kinds[f.look & 255].surface == water) p.y -= 0.13;
    return p + landCorner();
}
[shader("vertex")]
LandPoint landVertex(uint vertex : SV_VulkanVertexID) {
    LandPoint o;
    float3 n;
    o.world = landPoint(vertex, n);
    o.which = vertex / 6;
    // Sides that look away are never seen, so they shrink to nothing.
    o.place = dot(frame.eye - o.world, n) > 0 ? mul(frame.view, float4(o.world, 1)) : float4(0);
    return o;
}
[shader("vertex")]
float4 landShadowVertex(uint vertex : SV_VulkanVertexID) : SV_Position {
    float3 n, p = landPoint(vertex, n);
    return dot(frame.sun_direction, n) > 0 ? mul(frame.sun, float4(p, 1)) : float4(0);
}

[shader("fragment")]
float4 landPixel(LandPoint p) : SV_Target {
    Face f = frame.faces[p.which];
    Kind kind = frame.kinds[f.look & 255];
    uint axis = (f.place >> 24) / 2, u = (axis + 1) % 3, w = (axis + 2) % 3;
    float3 flat = 0; flat[axis] = (f.place >> 24) % 2 == 0 ? 1 : -1;
    float3 at = p.world - landCorner(), to_eye = frame.eye - p.world;
    float far = length(to_eye);
    float3 v = to_eye / far;
    float2 q = saturate(float2(at[u], at[w]) - float2((f.place >> (8 * u)) & 255, (f.place >> (8 * w)) & 255));
    float2 uv = axis == 0 ? float2(at.z, at.y) : axis == 1 ? at.xz : at.xy;
    float pixel = max(length(ddx(uv)), length(ddy(uv)));
    if (kind.glow > 0) {
        // A lamp: bright in the middle, with a dark frame.
        float2 e = 0.5 - abs(q - 0.5);
        float inside = smoothstep(0.06, 0.09 + pixel, min(e.x, e.y));
        return float4(hazy(lerp(float3(0.05, 0.035, 0.02), kind.color * kind.glow * (0.35 + 1.2 * min(e.x, e.y)), inside), -v, far), 1);
    }
    Material m = { kind.color, kind.surface };
    Surface s = surfaceOf(m, uv, pixel);
    if (kind.surface == grass && axis != 1) {
        // Grass hangs over the soil below it.
        float edge = frac(at.y) - 0.62 - 0.35 * (cloud(float2(uv.x * 7, 0.5), pixel * 7) - 0.5);
        Material under = { float3(0.32, 0.20, 0.12), soil };
        Surface below = surfaceOf(under, uv, pixel);
        if (edge < 0) { s = below; s.color *= lerp(0.6, 1, saturate(-edge * 6)); }
    }
    float3 n = lerp(bumped(p.world, flat, s.height), flat, saturate(far / 45));
    // Edges that stick out are worn round, so they catch the light.
    float worn = 0.055 + 0.05 * cloud(uv * 2, pixel * 2);
    uint round = f.look >> 16;
    if ((round & 1) != 0) n[u] -= pow(saturate(1 - q.x / worn), 2);
    if ((round & 2) != 0) n[u] += pow(saturate(1 - (1 - q.x) / worn), 2);
    if ((round & 4) != 0) n[w] -= pow(saturate(1 - q.y / worn), 2);
    if ((round & 8) != 0) n[w] += pow(saturate(1 - (1 - q.y) / worn), 2);
    n = normalize(n);
    float4 open = float4(f.look >> 8 & 3, f.look >> 10 & 3, f.look >> 12 & 3, f.look >> 14 & 3) / 3;
    float free = lerp(lerp(open.x, open.y, q.x), lerp(open.z, open.w, q.x), q.y);
    return float4(hazy(lit(p.world, flat, n, v, s, p.place.xy, lerp(0.35, 1, free)), -v, far), 1);
}

/// What a mirror would show in this direction.
float3 mirrored(float3 p, float3 d) {
    if (frame.strong == 0) return lerp(bounced(p, d), sky(d), saturate(d.y * 3));
    Hit h = { 150, float3(0), 0 };
    traceLand(p, d, h);
    if (h.color == 0) return heaven(d);
    float3 at = p + d * h.far + h.normal * 0.02;
    float sun = saturate(dot(h.normal, frame.sun_direction));
    if (sun > 0) sun *= sunlit(at, h.normal, float2(0));
    return hazy(paint(h.color) * (frame.sun_light * sun + bounced(at, h.normal)), d, h.far);
}
[shader("fragment")]
float4 landClearPixel(LandPoint p) : SV_Target {
    Face f = frame.faces[p.which];
    Kind kind = frame.kinds[f.look & 255];
    uint side = (f.place >> 24) == 7 ? 2 : f.place >> 24, axis = side / 2;
    float3 flat = 0; flat[axis] = side % 2 == 0 ? 1 : -1;
    float3 to_eye = frame.eye - p.world, at = p.world - landCorner();
    float far = length(to_eye);
    float3 v = to_eye / far, n = flat;
    if (kind.surface == water) {
        float t = frame.time, keep = exp(-far * 0.02);
        float2 a = at.xz * 0.55 + float2(t * 0.06, t * 0.045), b = at.xz * 1.3 - float2(t * 0.09, -t * 0.05);
        float pixel = far * 0.002;
        float h0 = cloud(a, pixel) + 0.5 * cloud(b, pixel);
        float hx = cloud(a + float2(0.05, 0), pixel) + 0.5 * cloud(b + float2(0.12, 0), pixel);
        float hz = cloud(a + float2(0, 0.05), pixel) + 0.5 * cloud(b + float2(0, 0.12), pixel);
        if (axis == 1) n = normalize(float3((h0 - hx) * 0.9 * keep, flat.y, (h0 - hz) * 0.9 * keep));
        // Look down through it: the deeper, the more colour.
        float3 down = refract(-v, n, 0.75);
        Hit floor = { 14, float3(0), 0 };
        traceLand(p.world + down * 0.02, down, floor);
        float depth = 1 - exp(-floor.far * 0.42), bend = 0.02 + 0.98 * pow(1 - saturate(dot(n, v)), 5);
        float3 light = bounced(p.world, float3(0, 1, 0)) + frame.sun_light * 0.35 * sunlit(p.world, flat, p.place.xy);
        float3 mirror = reflect(-v, n);
        mirror.y = max(mirror.y, 0.02);
        float3 shown = mirrored(p.world + n * 0.02, normalize(mirror))
            + 6 * shine(n, v, frame.sun_direction, 0.12, float3(0.02)) * frame.sun_light * saturate(dot(n, frame.sun_direction));
        // Foam where it gets shallow.
        float foam = saturate(1 - floor.far * 1.6) * smoothstep(0.45, 0.7, cloud(at.xz * 3 + t * 0.15, pixel * 3));
        float3 c = lerp(kind.color * light, shown, bend) + foam * light * 0.35;
        float cover = lerp(depth * 0.92, 1, bend);
        return float4(hazy(c, -v, far), saturate(cover + foam * 0.5));
    }
    float2 uv = axis == 0 ? at.zy : axis == 1 ? at.xz : at.xy, e = 0.5 - abs(frac(uv) - 0.5);
    float rim = 1 - smoothstep(0.03, 0.05, min(e.x, e.y)), bend = 0.05 + 0.95 * pow(1 - saturate(dot(n, v)), 5);
    float3 c = lerp(kind.color * bounced(p.world, n), mirrored(p.world + n * 0.02, reflect(-v, n)), saturate(bend * 1.5));
    c = lerp(c, kind.color * 0.6 * (bounced(p.world, n) + frame.sun_light * saturate(dot(n, frame.sun_direction)) * sunlit(p.world, n, p.place.xy)), rim);
    return float4(hazy(c, -v, far), lerp(saturate(0.25 + bend), 1, rim));
}
