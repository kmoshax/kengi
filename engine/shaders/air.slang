// The air: the light it sends on by itself, which is the colour of the sky, and how it hides what is far away.
__exported import frame;

/// Where the sun really is. `frame.sun_direction` is the moon's at night, and never quite as low.
float3 realSun() {
    float2 beside = normalize(frame.sun_direction.xz) * sqrt(1 - frame.day * frame.day);
    return float3(frame.day < 0 ? -beside.x : beside.x, frame.day, frame.day < 0 ? -beside.y : beside.y);
}

/// Where to look into the picture of the sky. It is finest around the sun and near the horizon, where most changes.
float2 placeInSky(float3 direction) {
    float2 sun = normalize(frame.sun_direction.xz) * (frame.day < 0 ? -1 : 1);
    float toward_sun = dot(normalize(direction.xz + float2(1e-5, 0)), sun);
    float around = sqrt(saturate(0.5 - 0.5 * toward_sun));
    float up = sqrt(1 - sqrt(1 - saturate(direction.y)));
    float2 size = float2(sky_around, sky_up);
    return (float2(around, up) * (size - 1) + 0.5) / size;
}

/// The sky without clouds, from the horizon up. A little light is left at night.
float3 clearSky(float3 direction) {
    float night = 1 - smoothstep(-0.20, 0.25, frame.day);
    float3 at_night = lerp(float3(0.030, 0.045, 0.080), float3(0.008, 0.014, 0.035), sqrt(saturate(direction.y)));
    return textures[sky_read].SampleLevel(smooth, placeInSky(direction), 0).rgb + at_night * night;
}

/// The colour of the air. Under a closed cover of clouds or of sand it is three times as bright above as at the horizon, on whatever side the sun is
/// (Moon and Spencer, "Illumination from a non-uniform sky", 1942). Sand is all around the eye, so it is nearly even.
float3 airColor(float3 direction) {
    float3 clear = clearSky(direction);
    if (frame.weather.closed <= 0) return clear;

    // At dusk nothing else is left. The middle of the sky is only half as bright as all of it on average.
    static const float sky_through = 0.5;
    float3 cover = (frame.weather.cover + clearSky(float3(0, 1, 0)) * sky_through) * frame.weather.lets;
    float bright = lerp((1 + 2 * saturate(direction.y)) / 3, 0.5 + 0.15 * saturate(direction.y), frame.weather.sand);
    return lerp(clear, cover * bright + clear * frame.weather.shows, frame.weather.closed);
}

/// The light of a probe that arrives from everywhere on a surface. It never falls below zero, not even opposite to a single strong light
/// (Graham Hazel, "Converting SH Radiance to Irradiance", 2017).
float3 lightOfProbe(Probe probe, float3 normal) {
    static const float3 hardly_any = 1e-6;

    float3 all = max(probe.all.rgb, hardly_any);
    float3 along_x = probe.side[0].rgb / 3;
    float3 along_y = probe.side[1].rgb / 3;
    float3 along_z = probe.side[2].rgb / 3;
    float3 length = max(sqrt(along_x * along_x + along_y * along_y + along_z * along_z), hardly_any);
    float3 toward = (normal.x * along_x + normal.y * along_y + normal.z * along_z) / length;

    // 0 when light comes from everywhere alike, and 1 when all of it comes from one side.
    float3 one_sided = saturate(length / all);
    float3 even = (1 - one_sided) / (1 + one_sided);
    float3 power = 1 + 2 * one_sided;
    return all * (even + (1 - even) * (power + 1) * pow(saturate(0.5 + 0.5 * toward), power));
}

/// Metres of air as thick as at height 0 between the eye and something. The air gets thinner by `falls` for each metre up.
float airOnWay(float3 direction, float far, float falls) {
    float rise = direction.y * far * falls;
    float average = abs(rise) < 1e-3 ? 1 : (1 - exp(-rise)) / rise;
    return far * average * exp(-frame.eye.y * falls);
}

/// The share of each colour that comes through. The gas takes blue light first and reaches far up. Haze lies low, so that valleys hold
/// more of it.
float3 throughAir(float3 direction, float far) {
    Air air = frame.air;
    return exp(-air.gas * airOnWay(direction, far, air.gas_falls) - air.haze_takes * airOnWay(direction, far, air.haze_falls) - frame.weather.mist * max(far - frame.weather.shelter, 0));
}

/// A part of the horizon that is as far away from the sun as this direction. Haze is brightest around the sun, so whoever looks down on a
/// city sees less of it than whoever looks at the horizon on the same side.
float3 horizonAsFarFromSun(float3 direction) {
    float3 sun = realSun();
    float2 sun_side = normalize(sun.xz);
    float2 across = float2(-sun_side.y, sun_side.x);
    float toward_sun = clamp(dot(direction, sun) / max(length(sun.xz), 1e-3), -1, 1);
    float aside = sqrt(1 - toward_sun * toward_sun) * (dot(direction.xz, across) < 0 ? -1 : 1);
    float2 there = sun_side * toward_sun + across * aside;
    return normalize(float3(there.x, 1e-4, there.y));
}

/// What the eye sees of a colour so far away. In the end only the sky is left.
float3 behindAir(float3 color, float3 direction, float far) {
    float3 air = airColor(direction.y > 0 ? direction : horizonAsFarFromSun(direction));
    return lerp(air, color, throughAir(direction, far));
}
