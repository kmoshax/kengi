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

/// What pictures say about a place.
struct Grown {
    /// How thick a beard grows here, and how deep age folds the skin. Only a face has these.
    float beard;
    float age;
    /// 1 on a nail, how much of that lies on nothing, how deep a line folds the skin, and how far tendons and veins raise it. Only hands
    /// have these.
    float nail;
    float nail_end;
    float line;
    float cord;
};

/// The picture of the face ends at 1, and those of other parts begin there.
Grown grownOver(FleshPoint input) {
    Toon toon = cast.toons[toon_index];
    float2 on_hand = input.uv * toon.uv.zw + toon.uv.xy;
    on_hand.x = abs(on_hand.x);
    float2 face = sampled(toon.base_map, input.uv, float4(0)).rg * float2(cast.features.beard, cast.features.age);
    float3 hand = sampled(toon.hands_map, on_hand, float4(0)).rgb;

    Grown grown = {};
    if (input.uv.x <= 1) {
        grown.beard = face.x;
        grown.age = face.y;
    } else if (all(on_hand > 0) && all(on_hand < 1)) {
        grown.nail = smoothstep(0.05, 0.45, hand.r);
        grown.nail_end = smoothstep(0.55, 0.95, hand.r);
        grown.line = hand.g;
        grown.cord = hand.b;
    }
    return grown;
}

/// Pores and the net of fine lines between them, and what age adds, in metres.
float skinHeight(FleshPoint input, Grown grown, float pixel) {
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
    height -= grown.age * 7e-4 + grown.line * 2.6e-4;
    height += grown.cord * 5e-4;
    // Skin is nowhere perfectly even.
    height += softNoise(at * 90, pixel * 90) * 1.5e-4;
    return height * (1 - 0.95 * grown.nail);
}

/// Hairs cut close: single dark points from near, and from far the shade that all of them have together.
float3 stubbled(float3 skin, float2 at, float thick, float pixel) {
    static const float hairs = face_width * 1100;
    float seen = stillSeen(hairs, pixel);
    Strewn hair = strewn(at * hairs);
    float here = lerp(0.42, smoothstep(0.42, 0.2, hair.near) * step(0.15, hair.which), seen);
    float uneven = 0.75 + 0.5 * softNoise(at * 40 + 5, pixel * 40);
    // What is seen of a hair under the skin is bluish.
    float3 under = skin * float3(0.72, 0.80, 0.86);
    return lerp(lerp(skin, under, thick * 0.6), cast.features.hair * 0.8, saturate(here * thick * uneven));
}

/// Earth and soot, wiped over the skin in patches.
float3 dirtied(float3 skin, float2 at, float pixel) {
    static const float3 earth = float3(0.10, 0.075, 0.05);
    float wide = softNoise(at * float2(7, 9) + 31, pixel * 9);
    float fine = softNoise(at * float2(70, 45) + 13, pixel * 70);
    float amount = smoothstep(0.42, 0.8, wide + (fine - 0.5) * 0.35) * 0.7 + 0.12 * fine;
    return lerp(skin, earth, saturate(amount * cast.features.dirt));
}

/// What is in the skin: melanin that makes it brown, and blood that makes it red.
float3 skinColor(FleshPoint input, Grown grown, float pixel) {
    static const float3 palest = float3(0.70, 0.49, 0.38);
    static const float3 melanin = float3(1.75, 2.05, 2.5);
    static const float3 redness = float3(0.10, 0.62, 0.52);

    Features own = cast.features;
    float lips = input.look.x;
    float patches = softNoise(input.uv * 22, pixel * 22) - 0.5;
    float spots = softNoise(input.uv * 110 + 3, pixel * 110) - 0.5;

    float brown = own.tone + patches * 0.10 + spots * 0.05 + input.look.z * 0.16 + grown.line * (0.10 + 0.25 * own.tone);
    // Freckles are where the sun gets to: on cheeks and nose.
    Strewn freckle = strewn(input.uv * face_width * 330 + patches * 0.8);
    float has_one = step(1 - own.freckles * (0.12 + 0.75 * input.look.y) * (1 - lips), freckle.which);
    float size = 0.16 + 0.22 * frac(freckle.which * 91.7);
    brown += has_one * smoothstep(size, size * 0.35, freckle.near) * 0.30 * (0.4 + 0.6 * frac(freckle.which * 37.1));

    float blood = own.blush * (0.22 + input.look.y * 0.9 + spots * 0.55 + patches * 0.35) + input.look.z * 0.25 + grown.age * 0.35 + grown.line * 0.4;
    float3 color = palest * exp(-melanin * max(brown, 0) - redness * max(blood, 0));
    // Lips are thin skin without melanin over a lot of blood.
    float3 lip = float3(0.52, 0.20, 0.18) * exp(-melanin * own.tone * 0.65) * (1 + spots * 0.3);
    color = stubbled(color, input.uv, grown.beard, pixel);
    color = lerp(color, lip, lips * 0.85);
    // Under a nail is little melanin and much blood, and nothing under its end.
    float3 nail = lerp(float3(0.62, 0.40, 0.34) * exp(-melanin * own.tone * 0.4), float3(0.66, 0.60, 0.50), grown.nail_end);
    return dirtied(lerp(color, nail, grown.nail * 0.85), input.uv, pixel);
}

/// Fine down catches light that comes along the skin (Koenderink and Pont, "The Secret of Velvety Skin", 2003).
float3 down(Flesh flesh, float amount) {
    float along = pow(1 - saturate(dot(flesh.smooth_normal, flesh.to_eye)), 3.5);
    float behind = pow(saturate(dot(-flesh.to_eye, frame.sun_direction) * 0.5 + 0.5), 2);
    float3 sun = frame.sun_light * sunlit(flesh.world, flesh.smooth_normal, flesh.pixel) * pastFace(flesh, frame.sun_direction)
        * saturate(dot(flesh.smooth_normal, frame.sun_direction) + 0.35) * (0.4 + 1.6 * behind);
    return (sun + bouncedAround(flesh.world, flesh.smooth_normal) * pastFace(flesh, reflect(-flesh.to_eye, flesh.smooth_normal))) * along * amount;
}

float3 skinLight(FleshPoint input) {
    Flesh flesh = fleshAt(input);
    float pixel = length(fwidth(input.uv));
    Grown grown = grownOver(input);
    flesh.fine_normal = bumped(input.world, flesh.smooth_normal, skinHeight(input, grown, pixel));

    float lips = input.look.x;
    float oil = input.look.w * cast.features.oil * (1 - 0.7 * cast.features.dirt) * (1 - 0.6 * grown.beard);
    float uneven = softNoise(input.uv * 60 + 11, pixel * 60) - 0.5;
    float rough = lerp(0.58 - oil * 0.14 + uneven * 0.08, 0.365, max(lips, grown.nail));

    float3 light = insideLight(flesh, skinColor(input, grown, pixel));
    light += outsideShine(flesh, rough, skinGrain(pixel));
    light += down(flesh, 0.10 * (1 - max(lips, grown.nail)));
    return light;
}
