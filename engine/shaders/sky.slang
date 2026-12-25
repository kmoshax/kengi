// The sky: sun, moon, stars and clouds, and what lies below the horizon.
import noise;
__exported import air;

/// Without sun, moon, stars and clouds. Below the horizon there is ground or sea at height 0, as far as one can see.
float3 sky(float3 direction) {
    if (direction.y >= 0) return airColor(direction);

    static const float3 up = float3(0, 1, 0);
    float height = max(frame.eye.y, 1);
    float3 ground = frame.ground * (frame.sun_light * frame.sun_direction.y + lightOfProbe(*frame.open, up));
    return behindAir(ground, direction, height / max(-direction.y, 1e-5));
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
