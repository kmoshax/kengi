// All the light on something solid, from what it tells about itself.
__exported import light;
__exported import seen;

/// What is green lets through light that is a little more yellow.
float3 throughLeaf(float3 color) {
    return color * float3(1.05, 1.15, 0.35);
}

/// What arrives at a place, before it is known how the surface is turned. Beside it almost the same arrives.
struct Arriving {
    Probe around;
    /// How much of the sun or the moon comes past whatever throws a shadow.
    float sun;
    FromLamps lamps;
};

static const float3 up = float3(0, 1, 0);
/// What something that grows mirrors from straight ahead.
static const float3 leaf_mirrors = 0.035;

bool grows(Seen seen) {
    return seen.nature == thin || seen.nature == crown;
}

float3 towardEye(float3 normal, float3 to_eye) {
    return dot(normal, to_eye) < 0 ? -normal : normal;
}

/// Something that grows stands among others of its kind, so most of what is left comes from above.
float3 towardLight(float3 normal) {
    return normalize(normal * 0.7 + up);
}

/// How much of each colour something plain mirrors from straight ahead.
float3 mirrorsOf(Seen seen) {
    return lerp(float3(0.04), seen.color, seen.share);
}

bool canMeetSun(Seen seen) {
    return seen.sun > 0 && (grows(seen) || dot(seen.normal, frame.sun_direction) > 0);
}

/// Everything is asked only once here, whatever it is asked for: each of these questions is a large program for a GPU.
Arriving arrivingAt(Seen seen, float3 world, float3 to_eye, bool meets_sun) {
    bool is_free = grows(seen);
    float3 normal = is_free ? towardEye(seen.normal, to_eye) : seen.normal;

    Arriving here = {};
    if (seen.nature == crown) here.around = *frame.open;
    else here.around = probeBeside(world, is_free ? float3(0) : normal);
    if (meets_sun) {
        here.sun = sunlit(world, is_free ? up : normal, 0);
        if (!is_free) here.sun = whereThingsTouch(here.sun, world, normal);
    }

    // Beside all other light a lamp may not show.
    float3 sun = frame.sun_light * here.sun * seen.sun * abs(dot(normal, frame.sun_direction));
    float around = brightest(lightOfProbe(here.around, is_free ? towardLight(normal) : normal) + sun);
    Lit lit = { world, normal, to_eye, seen.rough, is_free ? leaf_mirrors : mirrorsOf(seen) };
    here.lamps = lightOfLamps(lit, frame.lamp_count, around);
    return here;
}

float3 sunOn(Seen seen, Arriving here) {
    // A crown knows its own shade already, and the shadow maps show it a second time.
    return frame.sun_light * (seen.nature == crown ? min(seen.sun, here.sun) : seen.sun * here.sun);
}

/// Light on something that grows, and through it.
float3 lightOnThin(Seen seen, float3 to_eye, Arriving here) {
    float3 normal = towardEye(seen.normal, to_eye);
    float3 through = throughLeaf(seen.color) * seen.share;

    float facing = dot(normal, frame.sun_direction);
    float3 light = seen.color * max(facing, 0) + through * max(-facing, 0);
    if (facing > 0) light += 3.14159 * facing * shine(normal, to_eye, frame.sun_direction, seen.rough, leaf_mirrors);
    light *= sunOn(seen, here);

    float3 around = seen.open * lightOfProbe(here.around, towardLight(normal));
    float3 mirrored = around * (leaf_mirrors + 0.12 * grazing(normal, to_eye)) * saturate(normal.y + 0.4);
    return light + (seen.color + through * 0.5) * around + seen.color * here.lamps.arriving + here.lamps.shining + mirrored;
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
float3 lightOnMatte(Seen seen, Arriving here) {
    float facing = saturate(dot(seen.normal, frame.sun_direction));
    float3 arriving = facing * sunOn(seen, here) + here.lamps.arriving;
    arriving += lightOfProbe(here.around, seen.normal) * openFor(seen.color, seen.open);
    return seen.color * arriving;
}

float3 lightOnPlain(Seen seen, float3 to_eye, Arriving here) {
    float3 normal = seen.normal;
    float3 straight = mirrorsOf(seen);
    float3 body = seen.color * (1 - seen.share);

    float3 arriving = lightOfProbe(here.around, normal);
    float3 mirrored = lightOfProbe(here.around, reflect(-to_eye, normal));
    float3 color = body * here.lamps.arriving + here.lamps.shining;

    float facing = saturate(dot(normal, frame.sun_direction));
    if (facing > 0) {
        float3 shining = 3.14159 * shine(normal, to_eye, frame.sun_direction, seen.rough, straight);
        color += (body + shining) * facing * sunOn(seen, here);
    }

    // Around corners and inside joints less light arrives.
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - seen.rough);
    color += body * arriving * openFor(body, seen.open);
    return color + mirror_share * lerp(mirrored, arriving, seen.rough) * (1 - 0.6 * seen.rough) * seen.open;
}

/// All light that something sends to the eye because it is lit.
float3 lightFrom(Seen seen, float3 to_eye, Arriving here) {
    if (grows(seen)) return lightOnThin(seen, to_eye, here);
    return seen.rough == 1 ? lightOnMatte(seen, here) : lightOnPlain(seen, to_eye, here);
}

float3 lightFrom(Seen seen, float3 world, float3 to_eye) {
    return lightFrom(seen, to_eye, arrivingAt(seen, world, to_eye, canMeetSun(seen)));
}
