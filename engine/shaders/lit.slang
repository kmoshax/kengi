// All the light on something solid, from what it tells about itself.
__exported import light;
__exported import seen;

/// What is green lets through light that is a little more yellow.
float3 throughLeaf(float3 color) {
    return color * float3(1.05, 1.15, 0.35);
}

/// The light of the sun or the moon that reaches a surface, before it is known how the surface is turned.
float3 sunOn(Seen seen, float3 world, float3 side) {
    if (seen.sun <= 0) return 0;
    if (seen.nature == thin) return frame.sun_light * seen.sun * sunlit(world, side, 0);
    // A crown knows its own shade already, and the shadow maps show it a second time.
    if (seen.nature == crown) return frame.sun_light * min(seen.sun, sunlit(world, side, 0));
    return frame.sun_light * seen.sun * sunlitSolid(world, side);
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
    float3 toward_light = normalize(normal * 0.7 + up);
    float3 around = seen.open * (seen.nature == crown ? lightOfProbe(*frame.open, toward_light) : bouncedAround(world, toward_light));
    float3 mirrored = around * (straight + 0.12 * grazing(normal, to_eye)) * saturate(normal.y + 0.4);
    Lit lit = { world, normal, to_eye, seen.rough, straight };
    FromLamps lamps = lightOfLamps(lit, frame.lamp_count, brightest(around));
    return light + (seen.color + through * 0.5) * around + seen.color * lamps.arriving + lamps.shining + mirrored;
}

/// Light that bounces between the sides of a fold or a corner takes on their colour (Jimenez and others, "Practical Real-Time Strategies for
/// Accurate Indirect Occlusion", 2016).
float3 openFor(float3 color, float open) {
    float3 a = 2.0404 * color - 0.3324;
    float3 b = -4.7951 * color + 0.6417;
    float3 c = 2.7552 * color + 0.6903;
    return max(float3(open), ((open * a + b) * open + c) * open);
}

/// As rough as can be, such as soil: it mirrors nothing.
float3 lightOnMatte(Seen seen, float3 world) {
    float facing = saturate(dot(seen.normal, frame.sun_direction));
    float3 around = bounced(world, seen.normal);
    float3 arriving = facing > 0 ? facing * sunOn(seen, world, seen.normal) : float3(0);
    arriving += lightOfLamps({ world, seen.normal, seen.normal }, frame.lamp_count, brightest(around)).arriving;
    arriving += around * openFor(seen.color, seen.open);
    return seen.color * arriving;
}

float3 lightOnPlain(Seen seen, float3 world, float3 to_eye) {
    float3 normal = seen.normal;
    float3 straight = lerp(float3(0.04), seen.color, seen.share);
    float3 body = seen.color * (1 - seen.share);

    Probe around = probeBeside(world, normal);
    float3 arriving = lightOfProbe(around, normal);
    float3 mirrored = lightOfProbe(around, reflect(-to_eye, normal));

    Lit lit = { world, normal, to_eye, seen.rough, straight };
    FromLamps lamps = lightOfLamps(lit, frame.lamp_count, brightest(arriving));
    float3 color = body * lamps.arriving + lamps.shining;
    float facing = saturate(dot(normal, frame.sun_direction));
    if (facing > 0) {
        float3 shining = 3.14159 * shine(normal, to_eye, frame.sun_direction, seen.rough, straight);
        color += (body + shining) * facing * sunOn(seen, world, normal);
    }

    // Around corners and inside joints less light arrives.
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - seen.rough);
    color += body * arriving * openFor(body, seen.open);
    return color + mirror_share * lerp(mirrored, arriving, seen.rough) * (1 - 0.6 * seen.rough) * seen.open;
}

/// All light that something sends to the eye because it is lit.
float3 lightFrom(Seen seen, float3 world, float3 to_eye) {
    if (seen.nature == thin || seen.nature == crown) return lightOnThin(seen, world, to_eye);
    return seen.rough == 1 ? lightOnMatte(seen, world) : lightOnPlain(seen, world, to_eye);
}
