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

/// The clear sky, from the horizon up. A little light is left at night.
float3 airColor(float3 direction) {
    float night = 1 - smoothstep(-0.20, 0.25, frame.day);
    float3 at_night = lerp(float3(0.030, 0.045, 0.080), float3(0.008, 0.014, 0.035), sqrt(saturate(direction.y)));
    return textures[sky_read].SampleLevel(smooth, placeInSky(direction), 0).rgb + at_night * night;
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

/// The share of each colour that comes through. The gas takes blue light first and reaches far up. Haze lies low, so that valleys hold
/// more of it.
float3 throughAir(float3 direction, float far) {
    Air air = frame.air;
    return exp(-air.gas * airOnWay(direction, far, air.gas_falls) - air.haze_takes * airOnWay(direction, far, air.haze_falls));
}

/// What the eye sees of a colour so far away. In the end only the sky is left, as it is above that part of the horizon.
float3 behindAir(float3 color, float3 direction, float far) {
    float3 toward_horizon = normalize(float3(direction.x, max(direction.y, 0), direction.z) + float3(0, 1e-4, 0));
    return lerp(airColor(toward_horizon), color, throughAir(direction, far));
}
