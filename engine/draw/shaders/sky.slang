// The sky: sun, moon, stars and clouds.

float3 sky(float3 d) {
    float up = saturate(d.y), dust = frame.dust, light = smoothstep(-0.20, 0.25, frame.day), low = exp(-abs(frame.day) * 7);
    float3 horizon = lerp(float3(0.52, 0.86, 1.28), float3(1.15, 1.18, 1.18), dust), high = lerp(float3(0.07, 0.25, 0.86), float3(0.34, 0.62, 1.10), dust);
    float3 sun = frame.day < 0 ? -frame.sun_direction : frame.sun_direction;
    float s = saturate(dot(d, sun)), beside = saturate(dot(normalize(d.xz + 1e-4), normalize(sun.xz + 1e-4)) * 0.5 + 0.5);
    // A low sun shines through a lot of air, which leaves red near the horizon and purple above.
    horizon = lerp(horizon, lerp(float3(0.75, 0.50, 0.55), float3(2.1, 0.80, 0.26), beside * beside), low * 0.85);
    high = lerp(high, float3(0.20, 0.24, 0.62), low * 0.6);
    float3 c = lerp(horizon, high, pow(up, lerp(0.42, 0.55, dust))) * light;
    c += float3(1.0, 0.65, 0.35) * (0.25 * pow(s, 8) + 0.5 * pow(s, 64)) * light * lerp(0.5, 1, dust);
    c += lerp(float3(0.030, 0.045, 0.080), float3(0.008, 0.014, 0.035), pow(up, 0.5)) * (1 - light);
    // Below the horizon there is ground or sea, which fades into the haze.
    float3 below = (frame.cells != nullptr ? float3(0.28, 0.42, 0.46) : float3(0.62, 0.54, 0.43)) * (light + 0.03);
    return d.y < 0 ? lerp(c, below, smoothstep(0, 0.35, -d.y)) : c;
}
/// The sky as the eye sees it: with the sun or the moon, stars and clouds.
float3 heaven(float3 d) {
    float3 c = sky(d);
    if (d.y < 0) return c;
    float s = dot(d, frame.sun_direction), night = smoothstep(0.02, -0.18, frame.day);
    float3 disc = 0;
    if (frame.day >= 0) disc = frame.sun_light * 9 * smoothstep(0.99985, 0.99995, s);
    else {
        float face = 0.7 + 0.5 * cloud((d.xz - frame.sun_direction.xz) * 60, 0.05);
        disc = float3(1.5, 1.6, 1.8) * smoothstep(0.99972, 0.99980, s) * face + float3(0.05, 0.07, 0.11) * pow(saturate(s), 400);
    }
    if (night > 0) {
        // A few of many small cells hold a star.
        float3 q = d * 170, cell = floor(q);
        float bright = hash(cell);
        if (bright > 0.985) disc += (bright - 0.985) * 70 * night * smoothstep(0.42, 0.10, length(frac(q) - 0.5))
            * lerp(float3(1, 0.8, 0.6), float3(0.7, 0.85, 1), hash(cell + 7)) * saturate(d.y * 4);
    }
    // Clouds drift on a flat layer high up. Where the side toward the light is thinner, they are bright.
    float2 p = d.xz / (d.y + 0.10) * 1.5 + float2(frame.time * 0.004, frame.time * 0.0015);
    float pixel = 0.0025 / (d.y + 0.10);
    float2 step = frame.sun_direction.xz * 0.16;
    float a = cloud(p, pixel) * 0.72 + cloud(p * 3.1 + 9, pixel * 3.1) * 0.28;
    float b = cloud(p + step, pixel) * 0.72 + cloud((p + step) * 3.1 + 9, pixel * 3.1) * 0.28;
    float thick = smoothstep(0.52, 0.80, a) * smoothstep(0.03, 0.22, d.y);
    float3 lit = frame.sun_light * 0.42 * saturate(0.62 + (a - b) * 2.6) + sky(float3(0, 1, 0)) * 0.55
        + sky(normalize(d * float3(1, 0, 1) + float3(0, 0.05, 0))) * 0.35;
    c += disc * (1 - thick);
    return lerp(c, lit, thick * 0.88);
}

struct Pixel { float4 place : SV_Position; float2 at : AT; };
[shader("vertex")]
Pixel skyVertex(uint i : SV_VertexID) {
    Pixel o;
    o.at = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1);
    o.place = float4(o.at, 0, 1);
    return o;
}
[shader("fragment")]
float4 skyPixel(Pixel p) : SV_Target {
    float3 d = normalize(frame.forward + frame.right * p.at.x * frame.tan_x - frame.up * p.at.y * frame.tan_y);
    // From under water the sky is a bright patch above, and dark water everywhere else.
    if (under()) return float4(hazy(heaven(d), d, 14 - 11 * smoothstep(0.35, 0.75, d.y)), 1);
    return float4(heaven(d), 1);
}
