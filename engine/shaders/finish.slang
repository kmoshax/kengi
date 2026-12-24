// From light to the colours of the screen: air, glow, brightness, film colours and panels.

/// How much of the large picture is used, in each direction.
float2 part() {
    uint w, h;
    textures[hdr].GetDimensions(w, h);
    return float2(frame.drawn) / float2(w, h);
}
/// Bright areas roll off softly and lose colour, like on film. Dark areas keep their detail.
float3 film(float3 x) {
    float light = dot(x, float3(0.2126, 0.7152, 0.0722));
    // A little more colour and contrast around the middle, as film has.
    x = max(lerp(light, x, 1.08), 0) * pow(max(light, 1e-4) / 0.3, 0.10);
    x = lerp(x, light, saturate(light * 0.09));
    return saturate(x * (1 + x / 16) / (1 + x) * 1.12);
}

float3 tap(int which, float2 at, float2 size) { return textures[which].SampleLevel(smooth, (at + 0.5) / size, 0).rgb; }
/// A small picture made large without showing its squares.
float3 soft(int which, float2 uv) {
    uint w, h;
    textures[which].GetDimensions(w, h);
    float2 size = float2(w, h), at = uv * size - 0.5, f = frac(at), low = floor(at);
    float2 a = (1 - f) * (1 - f) * (1 - f) / 6, b = (4 - 6 * f * f + 3 * f * f * f) / 6, e = f * f * f / 6, d = 1 - a - b - e;
    float2 left = low - 0.5 + b / (a + b), right = low + 1.5 + e / (d + e), first = a + b, second = d + e;
    return (tap(which, float2(left.x, left.y), size) * first.x + tap(which, float2(right.x, left.y), size) * second.x) * first.y
        + (tap(which, float2(left.x, right.y), size) * first.x + tap(which, float2(right.x, right.y), size) * second.x) * second.y;
}

/// Eyes adjust to the dark, slowly and only so far: a shooter must not go blind in a doorway.
[shader("compute")] [numthreads(1, 1, 1)]
void adapt() {
    float sum = 0;
    for (int i = 0; i < 1024; i++) {
        // The middle of the picture matters most.
        float2 at = float2((i + 0.5) / 1024, frac(i * 0.61803399)) * 0.8 + 0.1;
        at *= part();
        float3 c = textures[hdr].SampleLevel(smooth, at, 0).rgb;
        sum += log2(clamp(dot(c, float3(0.2126, 0.7152, 0.0722)), 0.002, 8));
    }
    // Nights stay dark, but not so dark that nobody can play.
    float wanted = clamp(lerp(0.085, 0.30, smoothstep(-0.15, 0.10, frame.day)) / exp2(sum / 1024), 0.45, 7);
    float before = frame.adapted[0], dt = clamp(frame.time - frame.adapted[1], 0, 0.1);
    frame.adapted[0] = before <= 0 ? wanted : before * pow(wanted / before, 1 - exp(-dt * (wanted < before ? 5 : 2)));
    frame.adapted[1] = frame.time;
}

/// What shines spreads a little, as in an eye or a lens. Each picture is a quarter the size of the one before.
[shader("compute")] [numthreads(8, 8, 1)]
void glow(uint3 id : SV_DispatchThreadID) {
    uint level = first_joint, w, h, from_w, from_h;
    images[glow_written + level].GetDimensions(w, h);
    if (id.x >= w || id.y >= h) return;
    int from = level == 0 ? hdr : glow_read + level - 1;
    textures[from].GetDimensions(from_w, from_h);
    float2 unit = 1 / float2(from_w, from_h), uv = (id.xy + 0.5) * 4 * unit, end = 1;
    if (level == 0) {
        uv *= part();
        end = (float2(frame.drawn) - 0.5) * unit;
    }
    float3 sum = 0;
    float total = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 at = float2(x, y) * 1.6;
        float3 c = textures[from].SampleLevel(smooth, min(uv + at * unit, end), 0).rgb;
        // One very bright dot must not flicker over half the picture.
        float weight = exp(-dot(at, at) * 0.16) / (level == 0 ? 1 + dot(c, float3(0.2, 0.7, 0.1)) * 0.25 : 1);
        sum += min(c, 60) * weight;
        total += weight;
    }
    images[glow_written + level][id.xy] = float4(sum / total, 1);
}

/// How far away a pixel is along the view, and the way to it.
float away(int2 at) { return 0.05 / max(textures[depth].Load(int3(at, 0)).r, 1e-6); }
float3 toward(float2 uv) {
    float2 p = uv * 2 - 1;
    return frame.forward + frame.right * p.x * frame.tan_x - frame.up * p.y * frame.tan_y;
}
/// At half size: r is how open a place is to its surroundings, g is how much sunlight the air in front of it holds.
[shader("compute")] [numthreads(8, 8, 1)]
void air(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(frame.drawn);
    if (any(id.xy >= (frame.drawn + 1) / 2)) return;
    int2 at = min(int2(id.xy) * 2, size - 1);
    float2 unit = 1 / float2(size);
    float z = away(at);
    float3 way = toward((at + 0.5) * unit), p = way * z;
    // Sixteen patterns next to each other, which the last pass blurs together.
    float turn = frac(((id.x & 3) * 4 + (id.y & 3) * 7) / 16.0 + 0.03), open = 1;
    if (z < 80) {
        float zl = away(at - int2(1, 0)), zr = away(at + int2(1, 0)), zu = away(at - int2(0, 1)), zd = away(at + int2(0, 1));
        float3 dx = abs(zl - z) < abs(zr - z) ? p - toward((at + float2(-0.5, 0.5)) * unit) * zl : toward((at + float2(1.5, 0.5)) * unit) * zr - p;
        float3 dy = abs(zu - z) < abs(zd - z) ? p - toward((at + float2(0.5, -0.5)) * unit) * zu : toward((at + float2(0.5, 1.5)) * unit) * zd - p;
        float3 n = normalize(cross(dy, dx));
        if (dot(n, p) > 0) n = -n;
        const float reach = 0.8;
        float radius = min(reach / (z * frame.tan_y) * 0.5 * size.y, 160), sum = 0;
        for (int i = 0; i < 12; i++) {
            float a = 6.283 * turn + i * 2.39996, r = radius * sqrt((i + turn) / 12);
            int2 there = clamp(at + int2(float2(cos(a), sin(a)) * r), 0, size - 1);
            float3 v = toward((there + 0.5) * unit) * away(there) - p;
            float d = dot(v, v);
            sum += max(0, dot(v, n) - 0.004 * z - 0.015) / (d + 0.02) * saturate(1 - d / (reach * reach));
        }
        open = lerp(saturate(1 - sum * 0.20), 1, saturate(z / 40 - 1));
    }
    float light = 0;
    if (frame.dust > 0.02) {
        float far = min(z, 45), last = 0;
        for (int i = 0; i < 20; i++) {
            float t = far * pow((i + turn) / 20, 1.5), here = t;
            float4 s = mul(frame.sun, float4(frame.eye + way * t, 1));
            float2 uv = s.xy * 0.5 + 0.5;
            bool outside = any(uv < 0) || any(uv > 1);
            light += (here - last) * (outside ? 1 : textures[shadow_map].SampleCmpLevelZero(compare, uv, s.z + 0.0005));
            last = here;
        }
        light *= length(way);
    }
    images[air_written][id.xy] = float4(open, light, z, 0);
}

[shader("compute")] [numthreads(8, 8, 1)]
void finish(uint3 id : SV_DispatchThreadID) {
    uint w, h;
    images[screen].GetDimensions(w, h);
    if (id.x >= w || id.y >= h) return;
    float2 uv = (id.xy + 0.5) / float2(w, h);
    float2 used = part(), there = uv * float2(frame.drawn);
    float3 c = textures[hdr].SampleLevel(smooth, min(uv * used, used - 0.5 / float2(w, h)), 0).rgb;
    if (frame.drawn.y < h) {
        // Drawn smaller than the screen: give edges back some of their sharpness, without going past their surroundings.
        float3 low = c, high = c, sum = 0;
        for (int i = 0; i < 4; i++) {
            float2 o = float2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0);
            float3 s = textures[hdr].SampleLevel(smooth, clamp(uv * used + o / float2(w, h), 0, used - 0.5 / float2(w, h)), 0).rgb;
            low = min(low, s); high = max(high, s); sum += s;
        }
        c = clamp(c + (c - sum / 4) * 0.7, low, high);
    }
    if (frame.strong != 0) {
        // The sixteen half-size pixels around this one, without those that belong to something else.
        int2 own = int2(there);
        float z = away(own);
        float2 sum = 0;
        float total = 0;
        for (int y = -2; y < 2; y++) for (int x = -2; x < 2; x++) {
            float3 a = textures[air_read].Load(int3(clamp((own + 1) / 2 + int2(x, y), 0, int2(frame.drawn) / 2 - 1), 0)).rgb;
            float weight = 1 / (0.02 + abs(a.b - z) / z);
            sum += a.rg * weight;
            total += weight;
        }
        sum /= total;
        // Corners get little light from around, but sunlight reaches them all the same.
        float bright = saturate(dot(c, float3(0.2126, 0.7152, 0.0722)) * frame.adapted[0] * 0.7);
        c *= lerp(sum.r, 1, frame.cells != nullptr ? 0.4 + 0.6 * bright : bright * 0.8);
        float3 d = normalize(toward(uv));
        float ahead = dot(d, frame.sun_direction), mist = 0.0022 * frame.dust;
        c += frame.sun_light * sum.g * mist * (0.35 + 1.2 * pow(saturate(ahead * 0.5 + 0.5), 5));
    }
    float3 wide = frame.strong != 0 ? soft(glow_read + 1, uv) : textures[glow_read + 1].SampleLevel(smooth, uv, 0).rgb;
    float3 shine = textures[glow_read].SampleLevel(smooth, uv, 0).rgb * 0.45 + wide * 0.33 + soft(glow_read + 2, uv) * 0.22;
    c = lerp(c, shine, 0.055);
    float2 edge = uv - 0.5;
    c = film(c * frame.adapted[0] * (1 - 0.7 * dot(edge, edge)));
    c = select(c <= 0.0031308, c * 12.92, 1.055 * pow(c, 1 / 2.4) - 0.055);
    // Aim marks: four short lines around an open middle.
    float2 m = abs(float2(id.xy) + 0.5 - float2(w, h) * 0.5);
    float unit = h / 1080.0;
    if ((m.x < 1.1 * unit && m.y > 5 * unit && m.y < 13 * unit) || (m.y < 1.1 * unit && m.x > 5 * unit && m.x < 13 * unit)) c = lerp(c, 1, 0.75);
    // Flat shapes from the game, such as a list of things to choose from.
    uint panels = h * 0.5 - id.y > (frame.panel_top + 0.01) * h ? 0 : frame.panel_count;
    for (uint i = 0; i < panels; i++) {
        Panel p = frame.panels[i];
        float2 q = abs((float2(id.x + 0.5 - w * 0.5, h * 0.5 - id.y - 0.5)) / h - p.center) - p.size * 0.5;
        c = lerp(c, p.color, saturate(-max(q.x, q.y) * h + 0.5));
    }
    // One step of noise, so slow gradients do not show bands.
    c += (hash(float3(id.xy, frac(frame.time) * 61)) - 0.5) / 255;
    images[screen][id.xy] = float4(c, 1);
}
