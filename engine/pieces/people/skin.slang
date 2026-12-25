// Skin: its colour, its pores and lines, and the light in it.
import noise;
__exported import people.flesh;

/// The nearest and the second nearest of points that are strewn over a plane, one in each cell (Worley, 1996).
struct Strewn {
    float near;
    float second;
    /// A number from 0 to 1 that belongs to the nearest one.
    float which;
};

float2 hash2(float2 cell) {
    float3 mixed = frac(cell.xyx * float3(0.1031, 0.1030, 0.0973));
    mixed += dot(mixed, mixed.yzx + 33.33);
    return frac((mixed.xx + mixed.yz) * mixed.zy);
}

Strewn strewn(float2 at) {
    float2 cell = floor(at);
    Strewn found = { 8, 8, 0 };
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 other = cell + float2(x, y);
            float2 random = hash2(other);
            float far = length(other + 0.15 + random * 0.7 - at);
            if (far < found.near) {
                found.second = found.near;
                found.near = far;
                found.which = frac(random.x * 17.3 + random.y * 5.1);
            } else found.second = min(found.second, far);
        }
    }
    return found;
}

/// So wide is the picture of the face, in metres.
static const float face_width = 0.26;

/// Seven pores on one centimetre, and lines twice as close.
static const float pores = face_width * 700;
static const float lines = face_width * 1300;

/// How much is still to be seen of something so close together, from 0 to 1. `pixel` is how much of the picture one pixel is.
float stillSeen(float close, float pixel) {
    return 1 - smoothstep(0.25, 0.8, pixel * close);
}

/// How much those tilt the skin that are too small to be seen, squared.
float skinGrain(float pixel) {
    return 0.001 * (1 - stillSeen(pores, pixel)) + 0.002 * (1 - stillSeen(lines, pixel));
}

/// Pores and the net of fine lines between them, in metres.
float skinHeight(FleshPoint input, float pixel) {
    float2 at = input.uv;
    float lips = input.look.x;
    float pore_seen = stillSeen(pores, pixel);
    float line_seen = stillSeen(lines, pixel);

    float height = 0;
    if (pore_seen > 0) {
        Strewn pore = strewn(at * pores);
        float deep = lerp(0.35, 1, max(input.look.w, input.look.y * 0.6)) * (0.4 + 0.6 * pore.which);
        height -= smoothstep(0.42, 0.05, pore.near) * deep * 4.5e-5 * pore_seen * (1 - lips);
    }
    if (line_seen > 0) {
        Strewn net = strewn(at * lines * float2(1, 0.8));
        height += smoothstep(0, 0.3, net.second - net.near) * 1.4e-5 * line_seen * (1 - lips);
    }
    // Lips have long lines from inside to outside.
    if (lips > 0) {
        float across = softNoise(at * float2(900, 90), pixel * 900) + 0.6 * softNoise(at * float2(2100, 200) + 7, pixel * 2100);
        height += across * 1.3e-4 * lips;
    }
    // Skin is nowhere perfectly even.
    return height + softNoise(at * 90, pixel * 90) * 1.5e-4;
}

/// What is in the skin: melanin that makes it brown, and blood that makes it red.
float3 skinColor(FleshPoint input, float pixel) {
    static const float3 palest = float3(0.70, 0.49, 0.38);
    static const float3 melanin = float3(1.75, 2.05, 2.5);
    static const float3 redness = float3(0.10, 0.62, 0.52);

    Features own = cast.features;
    float lips = input.look.x;
    float patches = softNoise(input.uv * 22, pixel * 22) - 0.5;
    float spots = softNoise(input.uv * 110 + 3, pixel * 110) - 0.5;

    float brown = own.tone + patches * 0.10 + spots * 0.05 + input.look.z * 0.16;
    // Freckles are where the sun gets to: on cheeks and nose.
    Strewn freckle = strewn(input.uv * face_width * 330 + patches * 0.8);
    float has_one = step(1 - own.freckles * (0.12 + 0.75 * input.look.y) * (1 - lips), freckle.which);
    float size = 0.16 + 0.22 * frac(freckle.which * 91.7);
    brown += has_one * smoothstep(size, size * 0.35, freckle.near) * 0.30 * (0.4 + 0.6 * frac(freckle.which * 37.1));

    float blood = own.blush * (0.22 + input.look.y * 0.9 + spots * 0.55 + patches * 0.35) + input.look.z * 0.25;
    float3 color = palest * exp(-melanin * max(brown, 0) - redness * max(blood, 0));
    // Lips are thin skin without melanin over a lot of blood.
    float3 lip = float3(0.52, 0.20, 0.18) * exp(-melanin * own.tone * 0.65) * (1 + spots * 0.3);
    return lerp(color, lip, lips * 0.85);
}

/// Fine down catches light that comes along the skin (Koenderink and Pont, "The Secret of Velvety Skin", 2003).
float3 down(Flesh flesh, float amount) {
    float along = pow(1 - saturate(dot(flesh.smooth_normal, flesh.to_eye)), 3.5);
    float behind = pow(saturate(dot(-flesh.to_eye, frame.sun_direction) * 0.5 + 0.5), 2);
    float3 sun = frame.sun_light * sunlit(flesh.world, flesh.smooth_normal, flesh.pixel) * pastFace(flesh, frame.sun_direction)
        * saturate(dot(flesh.smooth_normal, frame.sun_direction) + 0.35) * (0.4 + 1.6 * behind);
    return (sun + bouncedAround(flesh.world, flesh.smooth_normal) * pastFace(flesh, reflect(-flesh.to_eye, flesh.smooth_normal))) * along * amount;
}

float4 skinSeen(FleshPoint input) {
    Flesh flesh = fleshAt(input);
    float pixel = length(fwidth(input.uv));
    flesh.fine_normal = bumped(input.world, flesh.smooth_normal, skinHeight(input, pixel));

    float lips = input.look.x;
    float oil = input.look.w * cast.features.oil;
    float uneven = softNoise(input.uv * 60 + 11, pixel * 60) - 0.5;
    float rough = lerp(0.58 - oil * 0.14 + uneven * 0.08, 0.365, lips);

    float3 light = insideLight(flesh, skinColor(input, pixel));
    light += outsideShine(flesh, rough, skinGrain(pixel));
    light += down(flesh, 0.10 * (1 - lips));
    return seenFlesh(flesh, light);
}
