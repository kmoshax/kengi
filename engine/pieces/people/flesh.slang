// Light in whatever is alive: it goes in, wanders about, and comes out redder a little further on.
__exported import lit;
__exported import people.body;

struct FleshPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    /// Lips, blood, dark and oil.
    float4 look : LOOK;
    /// Which way the place is open, and how much of it.
    float4 open : OPEN;
};

FleshPoint fleshPoint(uint which) {
    Posed point = posed(which, own_joint);
    float4 open = fromBytes(point.from.open);

    FleshPoint output;
    output.world = point.world;
    output.place = toScreen(point.world);
    output.normal = point.normal;
    output.uv = point.from.uv;
    output.look = fromBytes(point.from.color);
    output.open = float4(turned(point.bone, open.xyz * 2 - 1), open.w);
    return output;
}

/// What is needed to light one place on somebody.
struct Flesh {
    float3 world;
    float3 to_eye;
    /// Without and with pores and lines. Light that wandered inside knows little of them.
    float3 smooth_normal;
    float3 fine_normal;
    float4 open;
    /// How strongly it bends, in turns for each metre.
    float bends;
    float2 pixel;
};

Flesh fleshAt(FleshPoint input) {
    Flesh flesh;
    flesh.world = input.world;
    flesh.to_eye = normalize(frame.eye - input.world);
    flesh.smooth_normal = normalize(input.normal);
    flesh.fine_normal = flesh.smooth_normal;
    flesh.open = float4(normalize(input.open.xyz), input.open.w);
    flesh.bends = length(fwidth(flesh.smooth_normal)) / max(length(fwidth(input.world)), 1e-7);
    flesh.pixel = input.place.xy;
    return flesh;
}

/// How far light of each colour wanders in skin, in metres.
static const float3 wanders = float3(3.7, 1.4, 0.7) * 1e-3;

/// The share of a far light that arrives, where light also comes over from brighter places beside it. It is a smooth stand-in for the
/// table of Penner, "Pre-Integrated Skin Shading", 2011.
float3 wandered(Flesh flesh, float3 to_light) {
    float3 facing = lerp(dot(flesh.fine_normal, to_light), dot(flesh.smooth_normal, to_light), float3(0.75, 0.4, 0.2));
    float3 width = min(wanders * flesh.bends * 2.5, 0.8);
    return (facing + sqrt(facing * facing + width * width)) * 0.5 / (1 + width * 0.35);
}

/// How much of a far light comes past nose, brows and lids, from 0 to 1. The place is open in a cone around `open.xyz`.
float pastFace(Flesh flesh, float3 to_light) {
    static const float soft = 0.32;
    float widest = acos(sqrt(saturate(1 - flesh.open.w)));
    float away = acos(clamp(dot(flesh.open.xyz, to_light), -1, 1));
    return smoothstep(widest + soft, widest - soft, away);
}

/// Light that bounces between the sides of a fold takes on their colour (Jimenez and others, "Practical Real-Time Strategies for
/// Accurate Indirect Occlusion", 2016).
float3 openFor(float3 color, float open) {
    float3 a = 2.0404 * color - 0.3324;
    float3 b = -4.7951 * color + 0.6417;
    float3 c = 2.7552 * color + 0.6903;
    return max(float3(open), ((open * a + b) * open + c) * open);
}

/// Everything that comes out of the inside again.
float3 insideLight(Flesh flesh, float3 color) {
    float sun = sunlit(flesh.world, flesh.smooth_normal, flesh.pixel) * pastFace(flesh, frame.sun_direction);
    // At the edge of a shadow it is red light that gets furthest in.
    float3 sun_inside = pow(float3(sun), float3(0.7, 1, 1.15));
    float3 light = frame.sun_light * sun_inside * wandered(flesh, frame.sun_direction);

    float3 toward_open = normalize(flesh.smooth_normal + flesh.open.xyz * (1 - flesh.open.w));
    light += bounced(flesh.world, toward_open) * openFor(color, flesh.open.w);
    light += (lamplight(flesh.world, flesh.smooth_normal) + flashlight(flesh.world, flesh.smooth_normal)) * lerp(0.4, 1, flesh.open.w);
    return light * color;
}

/// What mirrors on top: the rougher skin, and over a part of it a thin film of oil or water.
float3 outsideShine(Flesh flesh, float rough, float film) {
    static const float3 straight = float3(0.028);
    float3 normal = flesh.fine_normal;
    float3 to_eye = flesh.to_eye;

    float3 sum = 0;
    float light = saturate(dot(normal, frame.sun_direction));
    if (light > 0) {
        float sun = sunlit(flesh.world, flesh.smooth_normal, flesh.pixel) * pastFace(flesh, frame.sun_direction);
        float3 shining = lerp(shine(normal, to_eye, frame.sun_direction, rough, straight),
                              shine(normal, to_eye, frame.sun_direction, rough * 0.55, straight), film);
        sum += 3.14159 * shining * frame.sun_light * light * sun;
    }

    // The mirror picture of everything around. Folds and nostrils mirror nothing but themselves (Lagarde, 2014).
    float3 mirror = reflect(-to_eye, normal);
    float3 share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - rough) * 0.7;
    float seen = saturate(pow(saturate(dot(normal, to_eye)) + flesh.open.w, 2) - 1 + flesh.open.w);
    return sum + share * bounced(flesh.world, normalize(lerp(mirror, normal, rough * rough))) * seen;
}

float4 seenFlesh(Flesh flesh, float3 color) {
    float far = length(frame.eye - flesh.world);
    return float4(hazy(color, -flesh.to_eye, far), 1);
}
