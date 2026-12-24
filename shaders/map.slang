// The map, with materials made from noise.

struct MeshPoint {
    precise float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    nointerpolation uint material : MATERIAL;
};
[shader("vertex")]
MeshPoint meshVertex(uint vertex : SV_VertexID, uint material : SV_VulkanInstanceID) {
    Vertex v = frame.vertices[vertex];
    MeshPoint o;
    o.place = mul(frame.view, float4(v.position, 1));
    o.world = v.position;
    o.normal = v.normal;
    o.uv = v.uv;
    o.material = material;
    return o;
}
[shader("vertex")]
float4 meshShadowVertex(uint vertex : SV_VertexID) : SV_Position {
    return mul(frame.sun, float4(frame.vertices[vertex].position, 1));
}

/// Several sizes of noise at once, from the picture the engine makes when it starts. Sizes too small for this
/// pixel are left out, so nothing flickers far away.
float cloud(float2 p, float pixel) {
    float level = log2(max(pixel * 16, 1e-6));
    float big = pictures[0].SampleLevel(tiled, p / 64, level).r, small = pictures[0].SampleLevel(tiled, p * 8.3 / 64 + 0.37, level + 3.05).r;
    // Averaging makes noise flat, so give it back the range it had.
    return saturate((big * 0.82 + small * 0.18 - 0.5) * 1.25 + 0.5);
}
/// 1 inside a rectangle that is repeated everywhere, falling to 0 at its joints.
float joints(float2 p, float width, float pixel) {
    float2 d = 0.5 - abs(frac(p) - 0.5);
    float line = smoothstep(width * 0.4, width + pixel, min(d.x, d.y));
    return lerp(line, 1 - width * 2, saturate(pixel * 3));
}

/// What a surface is like at one point. `height` in metres makes the small bumps.
struct Surface { float3 color; float rough; float metal; float height; };

static const uint plaster = 0, brick = 1, concrete = 2, wood = 3, metal = 4, gravel = 5, dirt = 6, crate = 7, door = 8,
    barrel = 9, fence = 10, tiles = 11, sand = 12, rock = 13, grass = 14, bark = 15, leaves = 16;

/// All materials are made here from numbers, so they need no picture files and stay sharp up close.
Surface surfaceOf(Material m, float2 uv, float pixel) {
    Surface s = { m.tint, 0.85, 0, 0 };
    float big = cloud(uv * 0.45, pixel * 0.45), fine = cloud(uv * 9, pixel * 9);
    switch (m.kind) {
    case plaster: {
        // Old plaster, fallen off in places so the bricks show.
        float gone = smoothstep(0.60, 0.63, cloud(uv * 0.7 + 40, pixel * 0.7) + (fine - 0.5) * 0.12);
        float2 b = uv * float2(4, 12); b.x += floor(b.y) % 2 * 0.5;
        float line = joints(b, 0.07, pixel * 8);
        float3 bricks = lerp(float3(0.36, 0.33, 0.29), float3(0.42, 0.21, 0.15) * (0.7 + 0.6 * hash(float3(floor(b), 1))), line);
        s.color = lerp(m.tint * (0.72 + 0.5 * big) * (0.92 + 0.16 * fine), bricks, gone);
        s.height = lerp(0.012 + fine * 0.003, line * 0.005, gone);
        break;
    }
    case brick: {
        float2 b = uv * float2(4, 12); b.x += floor(b.y) % 2 * 0.5;
        float line = joints(b, 0.07, pixel * 8);
        s.color = lerp(float3(0.42, 0.40, 0.36), m.tint * (0.6 + 0.7 * hash(float3(floor(b), 1))), line) * (0.75 + 0.5 * big);
        s.height = line * 0.008 + fine * 0.002;
        break;
    }
    case concrete: {
        // Cast in panels, with rain marks running down.
        float line = joints(uv / float2(2.4, 1.2), 0.006, pixel);
        float rain = cloud(uv * float2(5, 0.35), pixel * 5);
        s.color = m.tint * (0.6 + 0.45 * big + 0.25 * rain) * (0.9 + 0.2 * fine) * lerp(0.6, 1, line);
        s.height = line * 0.004 + fine * 0.0025;
        s.rough = 0.8;
        break;
    }
    case wood: case door: case crate: {
        float2 p = m.kind == wood ? uv * float2(1, 6) : uv * float2(1, 5);
        float plank = floor(p.y), line = joints(float2(0.5, p.y), 0.03, pixel * 6);
        float grain = cloud(float2(uv.x * 2.5 + plank * 7.3, p.y * 5), pixel * 25);
        s.color = m.tint * (0.65 + 0.35 * hash(float3(plank, 4, 2)) + 0.5 * (grain - 0.35)) * lerp(0.35, 1, line);
        s.height = line * 0.005 + grain * 0.002;
        s.rough = 0.65 + 0.2 * grain;
        if (m.kind == crate) {
            // A frame of thicker boards and a diagonal one.
            float2 f = frac(uv), d = 0.5 - abs(f - 0.5);
            float edge = step(min(d.x, d.y), 0.1), cross = step(abs(f.x - f.y), 0.07);
            if (edge + cross > 0) { s.color = m.tint * (0.85 + 0.4 * (cloud(uv * float2(12, 12), pixel * 12) - 0.5)); s.height += 0.02; }
        }
        break;
    }
    case metal: case barrel: {
        float rust = smoothstep(0.50, 0.72, cloud(uv * 1.6 + 9, pixel * 1.6) + 0.25 * (fine - 0.5));
        s.color = lerp(m.tint * (0.85 + 0.3 * fine), float3(0.30, 0.13, 0.06) * (0.6 + 0.8 * fine), rust);
        s.metal = m.kind == metal ? 0.75 * (1 - rust) : 0;
        s.rough = lerp(0.42, 0.92, rust);
        s.height = rust * 0.002 * fine;
        if (m.kind == barrel) s.height += 0.01 * smoothstep(0.03, 0.0, abs(frac(uv.y * 3) - 0.5));
        break;
    }
    case gravel: case dirt: {
        float stones = cloud(uv * 14, pixel * 14), wet = smoothstep(0.56, 0.68, cloud(uv * 0.22 + 5, pixel * 0.22));
        s.color = m.tint * (0.55 + 0.35 * big + 0.55 * stones) * lerp(1, 0.55, wet);
        s.rough = lerp(0.95, 0.35, wet);
        s.height = stones * (m.kind == gravel ? 0.022 : 0.01) * (1 - 0.8 * wet);
        break;
    }
    case sand: {
        // Ripples from the wind, bent by larger dunes.
        float wave = sin((uv.x * 1.3 + uv.y * 0.5 + big * 5) * 14) * 0.5 + 0.5, keep = saturate(1.2 - pixel * 9);
        s.color = m.tint * (0.80 + 0.28 * big + 0.12 * fine) * (0.94 + 0.10 * wave * keep);
        s.height = (wave * 0.010 + fine * 0.004) * keep;
        s.rough = 0.95;
        break;
    }
    case rock: {
        // Layers laid down one on another, some softer than others.
        float bend = cloud(uv * 0.12 + 3, pixel * 0.12), h = uv.y * 1.35 + bend * 2.4;
        float band = cloud(float2(h * 1.1, floor(h) * 0.37), pixel * 1.3), crack = cloud(uv * float2(2.2, 6.5) + 21, pixel * 6.5);
        s.color = m.tint * lerp(0.62, 1.30, band) * (0.78 + 0.45 * crack) * lerp(float3(1), float3(1.10, 0.96, 0.84), band);
        s.height = band * 0.030 + smoothstep(0.30, 0.55, crack) * 0.020 + fine * 0.004;
        s.rough = 0.88;
        break;
    }
    case grass: {
        float blades = cloud(uv * float2(26, 19) + big * 3, pixel * 26);
        s.color = lerp(m.tint * 0.55, m.tint * float3(1.45, 1.30, 1.0), blades) * (0.7 + 0.6 * big);
        s.color = lerp(s.color, float3(0.46, 0.38, 0.17), smoothstep(0.55, 0.75, big) * 0.5);
        s.height = blades * 0.022;
        s.rough = 0.9;
        break;
    }
    case bark: {
        // A palm trunk: rings of old leaf stumps.
        float ring = frac(uv.y * 3.5 + 0.12 * sin(uv.x * 9)), rip = cloud(uv * float2(24, 3), pixel * 24);
        s.color = m.tint * (0.55 + 0.6 * smoothstep(0, 0.5, ring)) * (0.7 + 0.6 * rip);
        s.height = ring * 0.03 + rip * 0.008;
        s.rough = 0.92;
        break;
    }
    case leaves: {
        float leaf = cloud(uv * float2(5, 30) + big * 2, pixel * 30);
        s.color = m.tint * (0.45 + 1.25 * leaf) * (0.8 + 0.4 * big);
        s.height = leaf * 0.03;
        s.rough = 0.6;
        break;
    }
    case fence: { s.metal = 0.8; s.rough = 0.45; break; }
    default: {
        float line = joints(uv * 4, 0.03, pixel * 4);
        s.color = lerp(float3(0.3), m.tint, line);
        s.rough = 0.3;
        s.height = line * 0.003;
    }
    }
    return s;
}

/// Tilts the normal by how the height changes across neighbouring pixels.
float3 bumped(float3 world, float3 n, float height) {
    float3 dx = ddx(world), dy = ddy(world);
    float3 r1 = cross(dy, n), r2 = cross(n, dx);
    float det = dot(dx, r1);
    float3 slope = sign(det) * (ddx(height) * r1 + ddy(height) * r2);
    // However near the eye is, a joint never tilts more than about 35 degrees.
    slope *= min(1, 0.7 * abs(det) / max(length(slope), 1e-12));
    return normalize(abs(det) * n - slope);
}

/// Shiny reflection of one light, the way most engines do it (GGX).
float3 shine(float3 n, float3 v, float3 l, float rough, float3 f0) {
    float3 h = normalize(v + l);
    float a = rough * rough, nh = saturate(dot(n, h)), nl = saturate(dot(n, l)), nv = max(dot(n, v), 1e-3);
    float d = nh * nh * (a * a - 1) + 1, k = a * 0.5;
    float3 f = f0 + (1 - f0) * pow(1 - saturate(dot(h, v)), 5);
    return f * (a * a / (3.14159 * d * d)) * 0.25 / ((nl * (1 - k) + k) * (nv * (1 - k) + k));
}

/// All light on a surface. `flat` is the real side, `n` the one with bumps, and `open` how little is in the way of the sky.
float3 lit(float3 world, float3 flat, float3 n, float3 v, Surface s, float2 pixel, float open) {
    float3 f0 = lerp(float3(0.04), s.color, s.metal), body = s.color * (1 - s.metal);

    float3 c = 0;
    float light = saturate(dot(n, frame.sun_direction));
    if (light > 0 && dot(flat, frame.sun_direction) > 0)
        c += (body + 3.14159 * shine(n, v, frame.sun_direction, s.rough, f0)) * frame.sun_light * light * sunlit(world, flat, pixel);
    c += body * lamplight(world, n, v, s.rough);
    // Around corners and inside joints less light arrives.
    float3 arriving = bounced(world, n);
    c += body * arriving * open;
    float3 mirror = reflect(-v, n);
    c += (f0 + (1 - f0) * pow(1 - saturate(dot(n, v)), 5) * (1 - s.rough)) * lerp(bounced(world, mirror), arriving, s.rough) * (1 - 0.6 * s.rough) * open;
    return c;
}

[shader("fragment")]
float4 meshPixel(MeshPoint p) : SV_Target {
    Material m = frame.materials[p.material];
    float pixel = max(length(ddx(p.uv)), length(ddy(p.uv)));
    if (m.kind == fence) {
        float2 q = abs(frac(float2(p.uv.x + p.uv.y, p.uv.x - p.uv.y) * 12) - 0.5);
        if (max(q.x, q.y) < 0.42) discard;
    }
    Surface s = surfaceOf(m, p.uv, pixel);
    float3 to_eye = frame.eye - p.world;
    float far = length(to_eye);
    float3 v = to_eye / far, flat = normalize(p.normal);
    if (dot(flat, v) < 0) flat = -flat;
    float3 n = lerp(bumped(p.world, flat, s.height), flat, saturate(far / 40));
    n = normalize(n);
    return float4(hazy(lit(p.world, flat, n, v, s, p.place.xy, 1), -v, far), 1);
}
