// A living eye: a clear cornea in front of a deeper iris, the white around it, water at the lids, and what all of it mirrors.
import noise;
import mirror;
import people.sparks;
__exported import people.flesh;

struct EyePoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    /// Seen from in front, with 1 at the edge of the ball.
    float2 on_eye : ON_EYE;
    nointerpolation float3 across : ACROSS;
    nointerpolation float3 up : UP;
    nointerpolation float3 ahead : AHEAD;
    nointerpolation uint whose : WHOSE;
};

/// Everything here is counted in radiuses of the eyeball.
/// The coloured part is 11.7 mm wide (Ruefer and others, 2005).
static const float iris_size = 0.373;
/// The iris is flat and lies so far in front of the middle.
static const float iris_at = 0.89;
/// The cornea stands out by so much, and is rounder than the ball.
static const float cornea_rises = 0.14;
static const float cornea_rounder = 2.0;

EyePoint eyePoint(uint which) {
    Posed point = posed(which, own_joint);
    EyePoint output;
    output.world = point.world;
    output.before = point.before;
    output.place = toScreen(point.world);
    output.on_eye = point.from.uv;
    output.across = turned(point.bone, float3(1, 0, 0));
    output.up = turned(point.bone, float3(0, 1, 0));
    output.ahead = turned(point.bone, float3(0, 0, 1));
    output.whose = whose;
    return output;
}

/// The colours of the iris, from the pupil outward to 1. Its fibres run that way too.
float3 irisColor(float2 at, float pupil, float pixel) {
    float far = length(at);
    // Fibres are drawn together where the pupil is wide.
    float along = saturate((far - pupil) / (1 - pupil));

    float2 around = at / max(far, 1e-3);
    float coarse = softNoise(around * 5 + along * 0.9, pixel * 6);
    float fine = softNoise(around * 17 + along * 1.6 + 20, pixel * 18);
    float finest = softNoise(around * 38 + along * 2 + 50, pixel * 40);
    float fibres = coarse * 0.35 + fine * 0.40 + finest * 0.35;

    float3 base = cast.features.iris;
    float3 bright = base * 1.9 + float3(0.05, 0.035, 0.015);
    float3 color = lerp(base * 0.45, bright, smoothstep(0.3, 0.8, fibres));
    // A warmer collar around the pupil.
    color = lerp(color, color * float3(1.5, 1.05, 0.6), smoothstep(0.42, 0.12, along));
    color *= 0.75 + 0.5 * smoothstep(0.02, 0.3, along);
    // The dark ring where it ends.
    color *= lerp(1, 0.22, smoothstep(0.78, 1.0, far));
    return color * smoothstep(pupil - 0.03 - pixel, pupil + 0.03 + pixel, far);
}

/// The white of an eye is not white: warm, redder at the corners, with fine veins.
float3 whiteColor(float2 on_eye, float pixel) {
    float corner = smoothstep(0.38, 0.85, abs(on_eye.x));
    float2 bent = on_eye * float2(3, 9) + softNoise(on_eye * 7, pixel * 7) * 1.4;
    float vein = 1 - smoothstep(0, 0.045 + pixel * 4, abs(softNoise(bent, pixel * 9) - 0.5));
    float3 color = lerp(float3(0.58, 0.50, 0.47), float3(0.50, 0.29, 0.26), corner * 0.75);
    return color * lerp(float3(1), float3(0.9, 0.55, 0.5), vein * (0.12 + 0.45 * corner));
}

/// All light that arrives there. It comes round the edge a little, because an eye is not solid.
float3 eyeLight(EyePoint input, float3 normal) {
    float3 light = bouncedAround(input.world, normal) + lamplight(input.world, normal);
    float facing = (dot(normal, frame.sun_direction) + 0.25) / 1.25;
    if (facing > 0) light += frame.sun_light * facing * sunlit(input.world, input.ahead, input.place.xy);
    return light;
}

/// Water stands in waves on the white, while the cornea stays a still mirror (Jimenez and von der Pahlen, 2013).
float2 waves(float2 on_eye, float pixel) {
    float2 across = float2(softNoise(on_eye * 7, pixel * 7), softNoise(on_eye * 7 + 31, pixel * 7));
    return (across - 0.5) * 0.12;
}

/// How much of the world is not hidden from the mirror by lids, lashes and brows. `mirror` is seen from the eye itself.
float pastLids(float2 on_eye, float3 mirror) {
    float above = smoothstep(0.85, 0.35, mirror.y + max(on_eye.y, 0) * 1.6);
    float below = smoothstep(0.90, 0.45, -mirror.y - min(on_eye.y, 0) * 1.2);
    return above * below;
}

float3 eyeColor(EyePoint input) {
    float2 on_eye = input.on_eye;
    float aside = length(on_eye);
    float on_cornea = smoothstep(0.47, 0.33, aside);
    float pixel = length(fwidth(on_eye));
    float3x3 axes = float3x3(input.across, input.up, input.ahead);

    // The normal is counted out and not taken from the triangles, because a mirror shows every corner.
    float2 tilt = on_eye * lerp(1, cornea_rounder, on_cornea) + waves(on_eye, pixel) * (1 - on_cornea);
    float3 normal_inside = normalize(float3(tilt, sqrt(max(1 - dot(tilt, tilt), 0.02))));
    float3 normal = mul(normal_inside, axes);

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    // Light bends where it leaves the cornea, so the iris is seen somewhere else than straight behind it.
    float height = sqrt(max(1 - aside * aside, 0)) * (1 + cornea_rises * on_cornea);
    float3 bent = refract(-mul(axes, to_eye), normal_inside, 1 / 1.336);
    float2 on_iris = (on_eye + bent.xy * max(height - iris_at, 0) / max(-bent.z, 0.2)) / iris_size;

    // Lid and lashes shade the upper half.
    float shade = lerp(1, 0.35, smoothstep(-0.1, 1.0, on_iris.y));
    float3 iris = irisColor(on_iris, cast.pupil, pixel / iris_size)
        * (eyeLight(input, input.ahead) * shade + gathered(input.world, input.ahead, on_iris, input.place.xy) * 0.4);
    float3 round = float3(on_eye * 0.8, sqrt(max(1 - aside * aside, 0.05)));
    float3 white = whiteColor(on_eye, pixel) * eyeLight(input, normalize(mul(round, axes)));
    // The edge between both is soft, as if one lay a little over the other.
    float3 color = lerp(iris, white, smoothstep(0.90, 1.10, length(on_iris)));

    float3 mirror = reflect(-to_eye, normal);
    float share = 0.025 + 0.5 * grazing(normal, to_eye);
    float free = pastLids(on_eye, mul(axes, mirror));
    // What hides the world is skin, and it lies in the shade.
    float3 lids = bouncedAround(input.world, input.ahead) * float3(0.20, 0.10, 0.08);
    float3 world = free > 0 ? mirrored(input.world + input.ahead * 0.012, mirror) + sparks(input.world, input.ahead, mirror, input.place.xy) / share : 0;
    return color + lerp(lids, world, free) * share;
}

/// Water along the lower lid. It is only seen by what it mirrors.
float4 tearsSeen(FleshPoint input) {
    Flesh flesh = fleshAt(input);
    float3 mirror = reflect(-flesh.to_eye, flesh.smooth_normal);
    float share = 0.03 + 0.4 * grazing(flesh.smooth_normal, flesh.to_eye);
    float3 light = bouncedAround(input.world, mirror) + sparks(input.world, flesh.smooth_normal, mirror, input.place.xy) / share;
    return float4(light * flesh.open.w, share);
}

/// The shade that lids and lashes throw on the ball. `uv` goes from corner to corner, and from the lower lid up.
float4 lidShadeSeen(FleshPoint input) {
    float upper = smoothstep(0.45, 1.0, input.uv.y);
    float lower = smoothstep(0.22, 0.0, input.uv.y);
    float corners = smoothstep(0.16, 0.0, min(input.uv.x, 1 - input.uv.x));
    float shade = 1 - (1 - 0.82 * upper) * (1 - 0.45 * lower) * (1 - 0.6 * corners);
    // What is left there comes through the lids, and is red.
    return float4(float3(0.035, 0.012, 0.009) * bouncedAround(input.world, normalize(input.normal)), shade);
}
