// Light: probes for what bounces, lamps, the sun's shadow, and haze.

struct Hit { float far; float3 normal; uint color; };

float reaches(Node n, float3 from, float3 over, float far) {
    float3 a = (n.low - from) * over, b = (n.high - from) * over;
    float3 lo = min(a, b), hi = max(a, b);
    float near = max(max(max(lo.x, lo.y), lo.z), 0), leave = min(min(min(hi.x, hi.y), hi.z), far);
    return near <= leave ? near : 1e30;
}
/// The nearest triangle of the map, if it is nearer than what was hit before.
void traceMap(float3 from, float3 d, inout Hit h) {
    float3 over = 1 / select(abs(d) < 1e-7, 1e-7, d);
    uint waiting[24] = {};
    int top = 0;
    uint at = 0;
    if (reaches(frame.nodes[0], from, over, h.far) > 1e29) return;
    while (true) {
        Node n = frame.nodes[at];
        if (n.count > 0) {
            for (uint i = n.first; i < n.first + n.count; i++) {
                Triangle t = frame.triangles[i];
                float3 p = cross(d, t.v), s = from - t.corner, q = cross(s, t.u);
                float e = dot(t.u, p);
                if (abs(e) < 1e-9) continue;
                float a = dot(s, p) / e, b = dot(d, q) / e, far = dot(t.v, q) / e;
                if (a < 0 || b < 0 || a + b > 1 || far < 1e-4 || far >= h.far) continue;
                h.far = far;
                h.normal = normalize(cross(t.u, t.v));
                // Seen from behind, so from inside a wall.
                h.color = dot(h.normal, d) > 0 ? 0xffffffffu : 0x80000000u | t.material;
            }
        } else {
            float a = reaches(frame.nodes[n.first], from, over, h.far), b = reaches(frame.nodes[n.first + 1], from, over, h.far);
            uint near = a <= b ? n.first : n.first + 1, other = a <= b ? n.first + 1 : n.first;
            if (max(a, b) < 1e29 && top < 24) waiting[top++] = other;
            if (min(a, b) < 1e29) { at = near; continue; }
        }
        if (top == 0) return;
        at = waiting[--top];
    }
}

uint cellAt(int3 c) {
    if (any(c < 0) || any(c >= frame.size)) return 0;
    uint i = uint(c.y + frame.size.y * (c.x + frame.size.x * c.z));
    return frame.cells[i >> 2] >> (8 * (i & 3)) & 255;
}
float3 landCorner() { return float3(-frame.size.x / 2, 0, -frame.size.z / 2); }
static const uint glass = 17, water = 18;
/// Goes from block to block until one stops the light. Water and glass let it through, lamps do not.
void traceLand(float3 from, float3 d, inout Hit h) {
    d = select(abs(d) < 1e-6, 1e-6, d);
    float3 p = from - landCorner(), over = 1 / d;
    // Start where the ray enters the world.
    float3 a = -p * over, b = (float3(frame.size) - p) * over, lo = min(a, b), hi = max(a, b);
    float t = max(max(max(lo.x, lo.y), lo.z), 0), leave = min(min(min(hi.x, hi.y), hi.z), h.far);
    if (t >= leave) return;
    int3 c = clamp(int3(floor(p + d * (t + 1e-4))), 0, frame.size - 1), step = int3(sign(d));
    float3 each = abs(over), next = (float3(c) + select(d > 0, 1.0, 0.0) - p) * over;
    float3 n = lo.x >= t && t > 0 ? float3(1, 0, 0) : lo.y >= t && t > 0 ? float3(0, 1, 0) : float3(0, 0, 1);
    for (int i = 0; i < 400; i++) {
        uint k = cellAt(c);
        if (k != 0) {
            Kind kind = frame.kinds[k];
            if (kind.surface < glass || kind.glow > 0) {
                h.far = t;
                h.normal = -n * float3(step);
                h.color = 0x40000000u | k;
                return;
            }
        }
        if (next.x < next.y && next.x < next.z) { t = next.x; next.x += each.x; c.x += step.x; n = float3(1, 0, 0); }
        else if (next.y < next.z) { t = next.y; next.y += each.y; c.y += step.y; n = float3(0, 1, 0); }
        else { t = next.z; next.z += each.z; c.z += step.z; n = float3(0, 0, 1); }
        if (t >= leave) return;
    }
}

/// The nearest box along a ray. Few enough boxes to simply try all of them, on any GPU.
Hit trace(float3 from, float3 d, float reach, uint boxes) {
    Hit h = { reach, float3(0), 0 };
    for (uint i = 0; i < boxes; i++) {
        Box b = frame.boxes[i];
        float3 o = from - b.center, r = d;
        bool turned = b.yaw != 0 || b.pitch != 0;
        if (turned) { o = into(b, o); r = into(b, r); }
        r = select(abs(r) < 1e-6, 1e-6, r);
        float3 middle = -o / r, half = abs(b.size * 0.5 / r);
        float3 near = middle - half, leave = middle + half;
        float a = max(max(near.x, near.y), near.z), z = min(min(leave.x, leave.y), leave.z);
        if (a > z || z < 0 || max(a, 0) >= h.far) continue;
        h.far = max(a, 0);
        float3 n = near.x == a ? float3(1, 0, 0) : near.y == a ? float3(0, 1, 0) : float3(0, 0, 1);
        h.normal = turned ? outOf(b, n * -sign(r)) : n * -sign(r);
        h.color = b.color;
    }
    if (frame.nodes != nullptr) traceMap(from, d, h);
    if (frame.cells != nullptr) traceLand(from, d, h);
    return h;
}

float3 paint(uint color) {
    if (color == 0xffffffffu) return 0;
    if ((color & 0xc0000000u) == 0x40000000u) return frame.kinds[color & 255].color * 0.85;
    if ((color & 0x80000000u) != 0) return frame.materials[color & 0xffffff].tint * 0.85;
    return pow(float3(color & 255, color >> 8 & 255, color >> 16 & 255) / 255, 2.2);
}

int3 around(int3 c) { return ((c % frame.grid) + frame.grid) % frame.grid; }
uint probeAt(int3 c) { c = around(c); return c.x + frame.grid.x * (c.y + frame.grid.y * c.z); }
uint tagOf(int3 c) { return ((c.x & 1023) | (c.y & 1023) << 10 | (c.z & 1023) << 20) + 1; }

/// Bounced light on a surface, from the eight probes around it. Probes behind a wall count for almost nothing.
float3 bounced(float3 p, float3 n) {
    float3 at = (p + n * frame.spacing * 0.25 - frame.corner) / frame.spacing;
    int3 base = int3(floor(at));
    float3 f = at - base, sum = 0;
    float total = 0;
    for (int i = 0; i < 8; i++) {
        int3 o = int3(i & 1, i >> 1 & 1, i >> 2);
        int3 c = clamp(base + o, frame.window, frame.window + frame.grid - 1);
        Probe q = frame.probes[probeAt(c)];
        float3 to = p + n * 0.05 - (frame.corner + c * frame.spacing);
        float r = max(length(to), 1e-3);
        to /= r;
        float3 t = lerp(1 - f, f, o);
        float w = t.x * t.y * t.z + 1e-4;
        float facing = dot(-to, n) * 0.5 + 0.5;
        // A probe behind the surface cannot light it.
        w *= facing > 0.5 ? facing * facing : 1e-3;
        float open = q.all.w + to.x * q.side[0].w + to.y * q.side[1].w + to.z * q.side[2].w;
        float seen = saturate(1 - (r - open) / (0.4 * frame.spacing));
        // A flat wall between the probe and the point.
        float3 way = to * r, room = select(way > 0, q.ahead, q.back);
        float3 past = saturate((abs(way) - room) * 12);
        w *= max(max(seen * seen, 0.05) * (1 - past.x) * (1 - past.y) * (1 - past.z), 1e-5);
        if (q.count == 0 || q.tag != tagOf(c)) w = 0;
        sum += w * max(0, q.all.rgb + (n.x * q.side[0].rgb + n.y * q.side[1].rgb + n.z * q.side[2].rgb) * (2.0 / 3.0));
        total += w;
    }
    // Nobody measured the light here, so guess: a little of the sky, and less under roofs.
    if (frame.cells != nullptr && total <= 1e-7) return lerp(float3(0.34, 0.28, 0.20), float3(0.55, 0.72, 0.95), n.y * 0.5 + 0.5);
    return total > 1e-7 ? sum / total : lerp(float3(0.05, 0.045, 0.04), float3(0.16, 0.18, 0.21), n.y * 0.5 + 0.5);
}

/// Small lamps on walls and ceilings. They reach only a few metres.
float3 lamplight(float3 p, float3 n, float3 toward_eye, float rough) {
    float3 sum = 0;
    for (uint i = 0; i < frame.lamp_count; i++) {
        Lamp l = frame.lamps[i];
        float3 to = l.position - p;
        float far = dot(to, to), edge = 1 - far / (l.reach * l.reach);
        if (edge <= 0) continue;
        far = sqrt(far); to /= far;
        if (frame.cells != nullptr) {
            // A lamp block does not shine through walls.
            if (dot(n, to) <= 0) continue;
            Hit wall = { far - 0.87, float3(0), 0 };
            traceLand(p + n * 0.02, to, wall);
            if (wall.color != 0) continue;
        }
        far *= far;
        sum += float3(1.0, 0.72, 0.42) * 6 * saturate(dot(n, to)) * edge * edge / (far + 0.3);
    }
    return sum;
}

static const uint rays = 48;

[shader("compute")] [numthreads(16, 1, 1)]
void updateProbes(uint3 id : SV_DispatchThreadID) {
    uint n = frame.grid.x * frame.grid.y * frame.grid.z;
    if (id.x >= min(frame.updates, n)) return;
    uint which = (frame.first + id.x) % n;
    int3 c = int3(which % frame.grid.x, which / frame.grid.x % frame.grid.y, which / (frame.grid.x * frame.grid.y));
    c = frame.window + around(c - frame.window);
    float3 from = frame.corner + c * frame.spacing;
    // On a weak GPU one long row of rays holds up the whole picture, so it takes fewer and needs more time to settle.
    uint many = frame.strong != 0 ? rays : 24;
    // The same even spread of directions, turned a different way every time.
    float a = 6.283 * hash(float3(which % 977, frame.tick % 1009, 1)), b = hash(float3(which % 983, frame.tick % 1013, 2));
    float4 all = 0, x = 0, y = 0, z = 0;
    uint behind = 0;
    for (uint i = 0; i < many; i++) {
        float h = 1 - 2 * frac((i + 0.5) / many + b), t = a + i * 2.39996323, s = sqrt(1 - h * h);
        float3 d = float3(cos(t) * s, h, sin(t) * s);
        Hit hit = trace(from, d, 200, frame.traced);
        if (hit.far == 0) {
            // Inside something solid. Without a count nobody uses it.
            frame.probes[which].count = 0;
            frame.probes[which].tag = tagOf(c);
            return;
        }
        if (hit.color == 0xffffffffu) behind++;
        float3 light;
        if (hit.far >= 200) light = min(sky(d), 4);
        else {
            float3 p = from + d * hit.far + hit.normal * 0.01;
            float sun = saturate(dot(hit.normal, frame.sun_direction));
            if (sun > 0 && trace(p, frame.sun_direction, 200, frame.traced).far < 200) sun = 0;
            // Last time's probes light what we hit, so light keeps bouncing.
            light = paint(hit.color) * (frame.sun_light * sun + lamplight(p, hit.normal, hit.normal, 1) + bounced(p, hit.normal));
        }
        float4 v = float4(light, min(hit.far, frame.spacing * 2));
        all += v; x += v * d.x * 3; y += v * d.y * 3; z += v * d.z * 3;
    }
    if (behind > many / 4) {
        frame.probes[which].count = 0;
        return;
    }
    Probe q = frame.probes[which];
    if (q.tag != tagOf(c)) q.count = 0;
    q.tag = tagOf(c);
    float mix = max(1 / (q.count + 1), frame.fresh);
    q.all = lerp(q.all, all / many, mix);
    q.side[0] = lerp(q.side[0], x / many, mix);
    q.side[1] = lerp(q.side[1], y / many, mix);
    q.side[2] = lerp(q.side[2], z / many, mix);
    for (int k = 0; k < 3; k++) {
        float3 d = 0; d[k] = 1;
        q.ahead[k] = trace(from, d, 100, frame.level).far;
        q.back[k] = trace(from, -d, 100, frame.level).far;
    }
    q.count = min(q.count + 1, 1000);
    frame.probes[which] = q;
}

float sunlit(float3 p, float3 n, float2 pixel) {
    float4 s = mul(frame.sun, float4(p + n * 0.04, 1));
    float2 uv = s.xy * 0.5 + 0.5;
    if (any(uv < 0) || any(uv > 1)) {
        // Far away there is no shadow map, but blocks are quick to look through.
        if (frame.cells == nullptr) return 1;
        Hit h = { 200, float3(0), 0 };
        traceLand(p + n * 0.05, frame.sun_direction, h);
        return h.color == 0 ? 1 : 0;
    }
    // Sixteen samples in a disc, turned differently at each pixel to hide the pattern.
    float a0 = 6.283 * frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
    float lit = 0;
    int many = frame.strong != 0 ? 16 : 6;
    for (int i = 0; i < many; i++) {
        float r = sqrt((i + 0.5) / many) * 2.2, a = a0 + i * 2.39996;
        lit += textures[shadow_map].SampleCmpLevelZero(compare, uv + float2(cos(a), sin(a)) * r * frame.shadow_texel, s.z);
    }
    return lit / many;
}

/// Whether the eye is under water.
bool under() {
    if (frame.cells == nullptr) return false;
    uint k = cellAt(int3(floor(frame.eye - landCorner())));
    return k != 0 && frame.kinds[k].surface == water;
}
/// Dust in the air hides what is far away. Under water that happens much sooner.
float3 hazy(float3 c, float3 d, float far) {
    if (under()) {
        float light = smoothstep(-0.20, 0.25, frame.day) + 0.03;
        return lerp(frame.kinds[cellAt(int3(floor(frame.eye - landCorner())))].color * 0.7 * light, c * float3(0.55, 0.9, 0.95), exp(-far * 0.13));
    }
    return lerp(sky(d), c, exp(-max(far - 15, 0) * frame.haze));
}
