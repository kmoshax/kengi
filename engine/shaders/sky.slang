// The sky: sun, moon, stars and clouds, and what lies below the horizon.
import noise;
__exported import air;

/// Without sun, moon, stars and clouds. Below the horizon there is ground or sea at height 0, as far as one can see.
float3 sky(float3 direction) {
    if (direction.y >= 0) return airColor(direction);

    static const float3 up = float3(0, 1, 0);
    // It only shows where the world ends, which is far away, however low the eye is.
    static const float lowest_eye = 20;
    float height = max(frame.eye.y, lowest_eye);
    float3 ground = frame.ground * (frame.sun_light * frame.sun_direction.y + lightOfProbe(*frame.open, up));
    return behindAir(ground, direction, height / max(-direction.y, 1e-5));
}

float3 sunDisc(float toward_sun) {
    return frame.sun_light * 9 * smoothstep(0.99985, 0.99995, toward_sun);
}

float3 moonDisc(float3 direction, float toward_moon) {
    float spots = 0.7 + 0.5 * softNoise((direction.xz + realSun().xz) * 60, 0.05);
    float3 disc = float3(1.5, 1.6, 1.8) * smoothstep(0.99972, 0.99980, toward_moon) * spots;
    float3 glow_around = float3(0.05, 0.07, 0.11) * pow(saturate(toward_moon), 400);
    return disc + glow_around;
}

/// Stars are points. For each one there are about three that shine half as bright, so most of them can hardly be seen, and where lamps
/// blind the eye only the few bright ones are left.
void addStars(float3 direction, float night, inout float3 shining) {
    // A few of many small cells hold a star.
    static const float cells = 110;
    static const float share = 0.038;
    static const float faintest = 0.012;
    static const float brightest = 22;

    float3 cell = floor(direction * cells);
    float chosen = hash(cell);
    if (chosen > share) return;

    float3 own = float3(hash(cell + 7), hash(cell + 19), hash(cell + 31));
    float3 middle = normalize(cell + 0.25 + 0.5 * own);
    float pixel = 2 * frame.tan_y / frame.drawn.y;
    float bright = min(pow(chosen / share + 1e-4, -0.8), brightest);
    float away = length(direction - middle) / max(pixel, 0.0008);

    float3 color = lerp(float3(1, 0.86, 0.72), float3(0.78, 0.88, 1), own.x);
    shining += faintest * bright * night * exp(-1.8 * away * away) * color * saturate(direction.y * 4);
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
    // The more clouds there are, the smaller are the gaps between them.
    float gap = 0.87 - frame.weather.clouds;
    float thick = smoothstep(gap, gap + 0.28, here) * smoothstep(0.03, 0.22, direction.y) * (1 - frame.weather.sand);

    // Where the side toward the light is thinner, they are bright.
    float3 cloud_color = frame.sun_light * 0.42 * saturate(0.62 + (here - nearer_light) * 2.6) + sky(float3(0, 1, 0)) * 0.55
        + sky(normalize(direction * float3(1, 0, 1) + float3(0, 0.05, 0))) * 0.35;

    // From below, a closed cover shows only where it is thicker.
    cloud_color *= lerp(1, 1.45 - 0.85 * here, frame.weather.closed);

    color += shining * (1 - thick);
    return lerp(color, cloud_color, thick * 0.88);
}

/// The sky as the eye sees it: with the sun or the moon, stars and clouds.
float3 heaven(float3 direction) {
    float3 color = sky(direction);
    if (direction.y < 0) return color;

    float toward_sun = dot(direction, realSun());
    float night = smoothstep(0.02, -0.18, frame.day);

    float3 shining = 0;
    if (frame.day >= 0) shining = sunDisc(toward_sun);
    else shining = moonDisc(direction, -toward_sun);
    if (night > 0) addStars(direction, night, shining);

    return withClouds(direction, color, shining);
}
