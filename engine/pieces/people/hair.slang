// Hair as single strands, each a strip that always turns its side to the eye.
__exported import people.flesh;

struct HairPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 along : ALONG;
    /// From the root at 0 to the tip at 1.
    float part : PART;
    float cover : COVER;
    float open : OPEN;
    nointerpolation float random : RANDOM;
    nointerpolation float darkness : DARKNESS;
    nointerpolation uint whose : WHOSE;
};

HairPoint hairPoint(uint which) {
    Posed point = posed(which, own_joint);
    float4 look = fromBytes(point.from.color);
    float part = point.from.uv.y;
    float3 to_eye = frame.eye - point.world;
    float far = length(to_eye);
    float3 aside = normalize(cross(point.normal, to_eye / far));

    // It gets thinner toward its tip. One that is thinner than a pixel is drawn as wide as one, and lets as much more through.
    float half_width = abs(point.from.uv.x) * cast.hair_width * lerp(1, 0.25, part * part);
    float half_pixel = far * frame.tan_y / frame.drawn.y * 1.2;
    float seen = max(half_width, half_pixel);

    HairPoint output;
    output.world = point.world + aside * sign(point.from.uv.x) * seen;
    output.before = output.world - point.world + point.before;
    output.place = toScreen(output.world);
    output.along = point.normal;
    output.part = part;
    output.cover = half_width / seen;
    output.open = fromBytes(point.from.open).w;
    output.random = look.x;
    output.darkness = look.y;
    output.whose = whose;
    return output;
}

/// A shining band across hair, which moves toward the root or the tip with `along` (Scheuermann, "Practical Real-Time Hair
/// Rendering", 2004).
float band(float3 along, float3 to_eye, float3 to_light, float sharp) {
    float lengthwise = dot(along, normalize(to_eye + to_light));
    return pow(sqrt(saturate(1 - lengthwise * lengthwise)), sharp);
}

/// Light on a strand from one side: in it, off its front, off its back where it was coloured on the way, and through it.
float3 strandLight(HairPoint input, float3 along, float3 to_eye, float3 to_light, float3 color) {
    float lengthwise = dot(along, to_light);
    float around = sqrt(saturate(1 - lengthwise * lengthwise));
    float3 facing = normalize(to_eye - along * dot(along, to_eye));
    float uneven = (input.random - 0.5) * 0.12;

    return color * around * 0.55
        + 0.10 * band(normalize(along - facing * (0.09 + uneven)), to_eye, to_light, 90)
        + sqrt(color) * 0.16 * band(normalize(along + facing * (0.13 + uneven)), to_eye, to_light, 28)
        + sqrt(color) * 0.5 * pow(saturate(dot(-to_eye, to_light)), 6);
}

float4 hairSeen(HairPoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    float3 along = normalize(input.along);
    float3 facing = normalize(to_eye - along * dot(along, to_eye));

    float3 color = cast.features.hair * lerp(1.25, 0.3, input.darkness) * lerp(0.75, 1.3, input.random);
    // Near the root it lies in the shade of its neighbours.
    float shade = lerp(0.45, 1, input.part) * input.open;

    float3 light = strandLight(input, along, to_eye, frame.sun_direction, color)
        * frame.sun_light * sunlit(input.world, facing, input.place.xy);
    light += strandLight(input, along, to_eye, normalize(facing + float3(0, 0.8, 0)), color) * bouncedAround(input.world, facing);
    light += color * lamplight(input.world, facing);
    // Tips end softly.
    return float4(hazy(light * shade, -to_eye, far), input.cover * smoothstep(1.0, 0.75, input.part));
}
