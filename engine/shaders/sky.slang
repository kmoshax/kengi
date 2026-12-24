// The sky: sun, moon, stars and clouds.

/// 0 at night, 1 by day.
float daylight() {
    return smoothstep(-0.20, 0.25, frame.day);
}

float3 sky(float3 direction) {
    float upward = saturate(direction.y);
    float dust = frame.dust;
    float light = daylight();
    float low_sun = exp(-abs(frame.day) * 7);

    float3 horizon = lerp(float3(0.52, 0.86, 1.28), float3(1.15, 1.18, 1.18), dust);
    float3 high = lerp(float3(0.07, 0.25, 0.86), float3(0.34, 0.62, 1.10), dust);

    // At night frame.sun_direction is the moon's, and the sun is on the other side.
    float3 sun = frame.day < 0 ? -frame.sun_direction : frame.sun_direction;
    float toward_sun = saturate(dot(direction, sun));
    float beside_sun = saturate(dot(normalize(direction.xz + 1e-4), normalize(sun.xz + 1e-4)) * 0.5 + 0.5);

    // A low sun shines through a lot of air, which leaves red near the horizon and purple above.
    horizon = lerp(horizon, lerp(float3(0.75, 0.50, 0.55), float3(2.1, 0.80, 0.26), beside_sun * beside_sun), low_sun * 0.85);
    high = lerp(high, float3(0.20, 0.24, 0.62), low_sun * 0.6);

    float3 color = lerp(horizon, high, pow(upward, lerp(0.42, 0.55, dust))) * light;
    color += float3(1.0, 0.65, 0.35) * (0.25 * pow(toward_sun, 8) + 0.5 * pow(toward_sun, 64)) * light * lerp(0.5, 1, dust);
    color += lerp(float3(0.030, 0.045, 0.080), float3(0.008, 0.014, 0.035), pow(upward, 0.5)) * (1 - light);

    // Below the horizon there is ground or sea, which fades into the haze.
    float3 below = (frame.cells != nullptr ? float3(0.28, 0.42, 0.46) : float3(0.62, 0.54, 0.43)) * (light + 0.03);
    return direction.y < 0 ? lerp(color, below, smoothstep(0, 0.35, -direction.y)) : color;
}

float3 sunDisc(float toward_sun) {
    return frame.sun_light * 9 * smoothstep(0.99985, 0.99995, toward_sun);
}

float3 moonDisc(float3 direction, float toward_moon) {
    float spots = 0.7 + 0.5 * softNoise((direction.xz - frame.sun_direction.xz) * 60, 0.05);
    float3 disc = float3(1.5, 1.6, 1.8) * smoothstep(0.99972, 0.99980, toward_moon) * spots;
    float3 glow_around = float3(0.05, 0.07, 0.11) * pow(saturate(toward_moon), 400);
    return disc + glow_around;
}

void addStars(float3 direction, float night, inout float3 shining) {
    // A few of many small cells hold a star.
    static const float star_starts_at = 0.985;

    float3 position = direction * 170;
    float3 cell = floor(position);
    float bright = hash(cell);
    if (bright > star_starts_at) {
        float round = smoothstep(0.42, 0.10, length(frac(position) - 0.5));
        float3 color = lerp(float3(1, 0.8, 0.6), float3(0.7, 0.85, 1), hash(cell + 7));
        shining += (bright - star_starts_at) * 70 * night * round * color * saturate(direction.y * 4);
    }
}

float cloudCover(float2 position, float pixel_size) {
    return softNoise(position, pixel_size) * 0.72 + softNoise(position * 3.1 + 9, pixel_size * 3.1) * 0.28;
}

/// Clouds drift on a flat layer high up. They hide what is shining behind them.
float3 withClouds(float3 direction, float3 color, float3 shining) {
    float2 position = direction.xz / (direction.y + 0.10) * 1.5 + float2(frame.time * 0.004, frame.time * 0.0015);
    float pixel_size = 0.0025 / (direction.y + 0.10);
    float2 toward_light = frame.sun_direction.xz * 0.16;

    float here = cloudCover(position, pixel_size);
    float nearer_light = cloudCover(position + toward_light, pixel_size);
    float thick = smoothstep(0.52, 0.80, here) * smoothstep(0.03, 0.22, direction.y);

    // Where the side toward the light is thinner, they are bright.
    float3 cloud_color = frame.sun_light * 0.42 * saturate(0.62 + (here - nearer_light) * 2.6) + sky(float3(0, 1, 0)) * 0.55
        + sky(normalize(direction * float3(1, 0, 1) + float3(0, 0.05, 0))) * 0.35;

    color += shining * (1 - thick);
    return lerp(color, cloud_color, thick * 0.88);
}

/// The sky as the eye sees it: with the sun or the moon, stars and clouds.
float3 heaven(float3 direction) {
    float3 color = sky(direction);
    if (direction.y < 0) return color;

    float toward_light = dot(direction, frame.sun_direction);
    float night = smoothstep(0.02, -0.18, frame.day);

    float3 shining = 0;
    if (frame.day >= 0) shining = sunDisc(toward_light);
    else shining = moonDisc(direction, toward_light);
    if (night > 0) addStars(direction, night, shining);

    return withClouds(direction, color, shining);
}

struct SkyPoint {
    float4 place : SV_Position;
    float2 at : AT;
};

/// One triangle that covers the whole screen.
[shader("vertex")]
SkyPoint skyVertex(uint vertex : SV_VertexID) {
    SkyPoint output;
    output.at = float2(vertex == 1 ? 3 : -1, vertex == 2 ? 3 : -1);
    output.place = float4(output.at, 0, 1);
    return output;
}

[shader("fragment")]
float4 skyPixel(SkyPoint input) : SV_Target {
    float3 direction = normalize(frame.forward + frame.right * input.at.x * frame.tan_x - frame.up * input.at.y * frame.tan_y);
    // From under water the sky is a bright patch above, and dark water everywhere else.
    if (eyeIsUnderWater()) return float4(hazy(heaven(direction), direction, 14 - 11 * smoothstep(0.35, 0.75, direction.y)), 1);
    return float4(heaven(direction), 1);
}
