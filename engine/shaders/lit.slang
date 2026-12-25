// All the light on something solid, from what it tells about itself.
__exported import light;
__exported import seen;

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

/// What is green lets through light that is a little more yellow.
float3 throughLeaf(float3 color) {
    return color * float3(1.35, 1.25, 0.55);
}

/// The light of the sun or the moon that reaches a surface, before it is known how the surface is turned.
float3 sunOn(Seen seen, float3 world, float3 side) {
    return seen.sun > 0 ? frame.sun_light * seen.sun * sunlit(world, side, 0) : float3(0);
}

/// Light on something that grows, and through it.
float3 lightOnThin(Seen seen, float3 world, float3 to_eye) {
    static const float3 up = float3(0, 1, 0);
    static const float3 straight = 0.035;

    float3 normal = dot(seen.normal, to_eye) < 0 ? -seen.normal : seen.normal;
    float3 through = throughLeaf(seen.color) * seen.share;

    float facing = dot(normal, frame.sun_direction);
    float3 light = seen.color * max(facing, 0) + through * max(-facing, 0);
    if (facing > 0) light += 3.14159 * facing * shine(normal, to_eye, frame.sun_direction, seen.rough, straight);
    light *= sunOn(seen, world, up);

    // It stands among others of its kind, so most of what is left comes from above.
    float3 around = bouncedAround(world, normalize(normal * 0.7 + up)) * seen.open;
    float3 mirrored = around * (straight + 0.25 * grazing(normal, to_eye)) * saturate(normal.y + 0.4);
    return light + (seen.color + through * 0.5) * around + seen.color * (lamplight(world, normal) + flashlight(world, normal)) + mirrored;
}

float3 lightOnPlain(Seen seen, float3 world, float3 to_eye) {
    float3 normal = seen.normal;
    float3 straight = lerp(float3(0.04), seen.color, seen.share);
    float3 body = seen.color * (1 - seen.share);

    float3 color = body * (lamplight(world, normal) + flashlight(world, normal));
    float facing = saturate(dot(normal, frame.sun_direction));
    if (facing > 0) {
        float3 shining = 3.14159 * shine(normal, to_eye, frame.sun_direction, seen.rough, straight);
        color += (body + shining) * facing * sunOn(seen, world, normal);
    }

    // Around corners and inside joints less light arrives.
    Probe around = probeBeside(world, normal);
    float3 arriving = lightOfProbe(around, normal) * seen.open;
    float3 mirrored = lightOfProbe(around, reflect(-to_eye, normal)) * seen.open;
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - seen.rough);
    return color + body * arriving + mirror_share * lerp(mirrored, arriving, seen.rough) * (1 - 0.6 * seen.rough);
}

/// All light that something sends to the eye because it is lit.
float3 lightFrom(Seen seen, float3 world, float3 to_eye) {
    return seen.nature == thin ? lightOnThin(seen, world, to_eye) : lightOnPlain(seen, world, to_eye);
}
