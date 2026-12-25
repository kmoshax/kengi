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
    float3 tilted = abs(determinant) * normal - slope;
    // It has no slope when it lies in its own surface.
    float squared = dot(tilted, tilted);
    return squared > 1e-30 ? tilted / sqrt(squared) : normal;
}

/// Everything mirrors more when seen from the side (Schlick): 0 from straight ahead, 1 along the surface.
float grazing(float3 normal, float3 to_eye) {
    return pow(1 - saturate(dot(normal, to_eye)), 5);
}

/// Shiny reflection of one light, the way most engines do it (GGX). `straight` is what is mirrored from straight ahead.
float3 shine(float3 normal, float3 to_eye, float3 to_light, float rough, float3 straight) {
    float3 halfway = normalize(to_eye + to_light);
    float alpha = rough * rough;
    float normal_halfway = saturate(dot(normal, halfway));
    float normal_light = saturate(dot(normal, to_light));
    float normal_eye = max(dot(normal, to_eye), 1e-3);

    float spread = normal_halfway * normal_halfway * (alpha * alpha - 1) + 1;
    float shadowing = alpha * 0.5;
    float3 mirror_share = straight + (1 - straight) * grazing(halfway, to_eye);
    return mirror_share * (alpha * alpha / (3.14159 * spread * spread)) * 0.25
        / ((normal_light * (1 - shadowing) + shadowing) * (normal_eye * (1 - shadowing) + shadowing));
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
    color += body * (lamplight(world, normal) + flashlight(world, normal));

    // Around corners and inside joints less light arrives.
    Probe around = probeBeside(world, normal);
    float3 arriving = lightOfProbe(around, normal);
    color += body * arriving * open;

    float3 mirror = reflect(-to_eye, normal);
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - surface.rough);
    color += mirror_share * lerp(lightOfProbe(around, mirror), arriving, surface.rough) * (1 - 0.6 * surface.rough) * open;
    return color;
}
