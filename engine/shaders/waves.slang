// Water: its waves, what shines through it and what it mirrors.
import noise;
import world;
import lit;
__exported import mirror;

float waveHeight(float2 large, float2 small, float pixel_size) {
    return softNoise(large, pixel_size) + 0.5 * softNoise(small, pixel_size);
}

float3 waveNormal(float2 position, float up, float pixel_size, float far) {
    float time = frame.time;
    // Far away the waves lie flat, so they do not flicker.
    float strength = exp(-far * 0.02);
    float2 large = position * 0.55 + float2(time * 0.06, time * 0.045);
    float2 small = position * 1.3 - float2(time * 0.09, -time * 0.05);

    float here = waveHeight(large, small, pixel_size);
    float beside_x = waveHeight(large + float2(0.05, 0), small + float2(0.12, 0), pixel_size);
    float beside_z = waveHeight(large + float2(0, 0.05), small + float2(0, 0.12), pixel_size);
    return normalize(float3((here - beside_x) * 0.9 * strength, up, (here - beside_z) * 0.9 * strength));
}

/// A point on water, or on the side of some. `tint` is the colour of deep water, and `pixel` where on the screen it is.
float4 waterColor(float3 world, float3 flat_normal, float3 tint, float2 pixel) {
    float3 to_eye = frame.eye - world;
    float far = length(to_eye);
    to_eye /= far;

    float pixel_size = far * 0.002;
    float3 normal = flat_normal;
    bool is_level = abs(flat_normal.y) > 0.5;
    if (is_level) normal = waveNormal(world.xz, flat_normal.y, pixel_size, far);

    // Look down through it: the deeper, the more colour. 0.75 is how much light bends from air into water.
    float3 down = refract(-to_eye, normal, 0.75);
    Hit ground = nothingWithin(14);
    Ray ray = { world + down * 0.02, down };
    traceWorld(ray, ground);
    float depth_color = 1 - exp(-ground.far * 0.42);
    float mirror_share = 0.02 + 0.98 * grazing(normal, to_eye);
    float3 light = bounced(world, float3(0, 1, 0)) + frame.sun_light * 0.35 * sunlit(world, flat_normal, pixel);

    float3 mirror = reflect(-to_eye, normal);
    mirror.y = max(mirror.y, 0.02);
    float3 shown = mirrored(world + normal * 0.02, normalize(mirror))
        + 6 * shine(normal, to_eye, frame.sun_direction, 0.12, float3(0.02)) * frame.sun_light * saturate(dot(normal, frame.sun_direction));

    // Foam where it gets shallow.
    float foam = saturate(1 - ground.far * 1.6) * smoothstep(0.45, 0.7, softNoise(world.xz * 3 + frame.time * 0.15, pixel_size * 3));
    float3 color = lerp(tint * light, shown, mirror_share) + foam * light * 0.35;
    float cover = lerp(depth_color * 0.92, 1, mirror_share);
    return float4(hazy(color, -to_eye, far), saturate(cover + foam * 0.5));
}
