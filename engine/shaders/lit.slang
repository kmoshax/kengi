// All the light on a surface.
__exported import light;
__exported import surfaces;

/// Tilts the normal by how the height changes across neighbouring pixels.
float3 bumped(float3 world, float3 normal, float height) {
    float3 world_dx = ddx(world);
    float3 world_dy = ddy(world);
    float3 across_y = cross(world_dy, normal);
    float3 across_x = cross(normal, world_dx);
    float determinant = dot(world_dx, across_y);
    float3 slope = sign(determinant) * (ddx(height) * across_y + ddy(height) * across_x);
    // However near the eye is, a joint never tilts more than about 35 degrees.
    slope *= min(1, 0.7 * abs(determinant) / max(length(slope), 1e-12));
    return normalize(abs(determinant) * normal - slope);
}

/// All light on a surface. `flat_normal` is the real side, `normal` the one with bumps, and `open` how little is in the
/// way of the sky.
float3 lit(float3 world, float3 flat_normal, float3 normal, float3 to_eye, Surface surface, float2 pixel, float open) {
    float3 straight = lerp(float3(0.04), surface.color, surface.metal);
    float3 body = surface.color * (1 - surface.metal);

    float3 color = 0;
    float light = saturate(dot(normal, frame.sun_direction));
    if (light > 0 && dot(flat_normal, frame.sun_direction) > 0) {
        float3 shining = 3.14159 * shine(normal, to_eye, frame.sun_direction, surface.rough, straight);
        color += (body + shining) * frame.sun_light * light * sunlit(world, flat_normal, pixel);
    }
    FromLamps lamps = lightOfLamps(world, normal, to_eye, surface.rough, straight, frame.lamp_count);
    color += body * lamps.arriving + lamps.shining;

    // Around corners and inside joints less light arrives.
    float3 arriving = bounced(world, normal);
    color += body * arriving * open;

    float3 mirror = reflect(-to_eye, normal);
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - surface.rough);
    color += mirror_share * lerp(bounced(world, mirror), arriving, surface.rough) * (1 - 0.6 * surface.rough) * open;
    return color;
}
