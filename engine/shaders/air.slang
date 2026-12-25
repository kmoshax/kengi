// The air: the light it sends on by itself, which is the colour of the sky, and how it hides what is far away.
__exported import frame;

/// 0 at night, 1 by day.
float daylight() {
    return smoothstep(-0.20, 0.25, frame.day);
}

/// The clear sky, from the horizon up.
float3 airColor(float3 direction) {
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

    float3 color = lerp(high, horizon, exp(-upward * lerp(4.5, 2.8, dust))) * light;
    color += float3(1.0, 0.65, 0.35) * (0.25 * pow(toward_sun, 8) + 0.5 * pow(toward_sun, 64)) * light * lerp(0.5, 1, dust);
    return color + lerp(float3(0.030, 0.045, 0.080), float3(0.008, 0.014, 0.035), pow(upward, 0.5)) * (1 - light);
}

/// The light of a probe that arrives from everywhere on a surface.
float3 lightOfProbe(Probe probe, float3 normal) {
    float3 by_direction = normal.x * probe.side[0].rgb + normal.y * probe.side[1].rgb + normal.z * probe.side[2].rgb;
    return max(0, probe.all.rgb + by_direction * (2.0 / 3.0));
}

/// Metres of air as thick as at height 0 between the eye and something. The air gets thinner by `falls` for each metre up.
float airOnWay(float3 direction, float far, float falls) {
    float rise = direction.y * far * falls;
    float average = abs(rise) < 1e-3 ? 1 : (1 - exp(-rise)) / rise;
    return far * average * exp(-frame.eye.y * falls);
}

/// The share of each colour that comes through. Air takes blue light first and reaches far up. Haze takes all colours alike, and lies
/// low, so that valleys hold more of it.
float3 throughAir(float3 direction, float far) {
    static const float3 air_takes = float3(1.6, 3.6, 8.8) * 1e-5;
    static const float air_falls = 1.0 / 8000;
    static const float haze_falls = 1.0 / 500;
    return exp(-air_takes * airOnWay(direction, far, air_falls) - frame.haze * airOnWay(direction, far, haze_falls));
}

/// What the eye sees of a colour so far away. In the end only the sky is left, as it is above that part of the horizon.
float3 behindAir(float3 color, float3 direction, float far) {
    float3 toward_horizon = normalize(float3(direction.x, max(direction.y, 0), direction.z) + float3(0, 1e-4, 0));
    return lerp(airColor(toward_horizon), color, throughAir(direction, far));
}
