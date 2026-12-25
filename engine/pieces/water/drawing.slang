// Water: its waves, what shines through it and what it mirrors.
import lit;
import mirror;
import murk;
import noise;
import water.squares;
import water.surface;
import world;

static Sea sea = *(Sea*)frame.pieces[water_place];

/// How light bends from air into water, and the share of it that water mirrors when seen from straight above.
static const float bends = 0.75;
static const float least_mirrored = 0.02;

[shader("compute")] [numthreads(64, 1, 1)]
void waterSquares(uint3 id : SV_DispatchThreadID) {
    workOut(sea, id.y, id.x);
}

struct WaterPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// Where this water would be without waves.
    float2 rest : REST;
};

/// Toward the far edge of a patch every second line of quads moves onto the one before it.
float2 restingPoint(Patch patch, uint vertex, out float quad) {
    static const float2 corners[6] = {
        float2(0, 0), float2(1, 0), float2(1, 1),
        float2(0, 0), float2(1, 1), float2(0, 1),
    };
    uint number = vertex / 6;
    float2 line = float2(number % patch_quads, number / patch_quads) + corners[vertex % 6];
    quad = patch.side / patch_quads;

    float2 place = patch.corner + line * quad;
    float far = length(float3(place.x, sea.level, place.y) - frame.eye) / patch.side;
    float merged = saturate((far - (2 * patch_distance - 0.45)) / 0.4);
    float2 odd = frac(line * 0.5) * 2;
    place -= odd * merged * quad;
    quad *= 1 + merged;
    return place;
}

[shader("vertex")]
WaterPoint waterVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    WaterPoint output;
    float quad;
    output.rest = restingPoint(sea.patches[which], vertex, quad);
    output.world = float3(output.rest.x, sea.level, output.rest.y) + movedBy(sea, output.rest, quad);
    output.place = mul(frame.view, float4(output.world, 1));
    return output;
}

/// What comes from the surface itself, and how much is left of each colour behind it.
struct WaterLight {
    [[vk::location(0)]] [[vk::index(0)]] float4 light : SV_Target0;
    [[vk::location(0)]] [[vk::index(1)]] float4 left : SV_Target1;
};

/// Rough water mirrors less when seen from the side, because it never lies flat (Bruneton, "Real-time Realistic Ocean Lighting").
float mirrorShare(float3 normal, float3 to_eye, float strays) {
    float rough = sqrt(strays);
    float grazes = pow(1 - saturate(dot(normal, to_eye)), 5 * exp(-2.69 * rough)) / (1 + 22.7 * pow(rough, 1.5));
    return least_mirrored + (1 - least_mirrored) * grazes;
}

/// The sun in many small mirrors at once.
float3 glitter(float3 normal, float3 to_eye, float strays) {
    float rough = sqrt(sqrt(2 * strays + 2e-5));
    return 3.14159 * shine(normal, to_eye, frame.sun_direction, rough, float3(least_mirrored)) * frame.sun_light * saturate(dot(normal, frame.sun_direction));
}

/// The sky, and what stands around the water. Where hardly anything is mirrored, the sky will do.
float3 mirroredBy(float3 world, float3 normal, float3 to_eye, float strays, float share) {
    float3 way = reflect(-to_eye, normal);
    // Whatever looks away from the eye is hidden behind what looks at it, so more of the higher sky is seen.
    way.y = max(way.y, 0.01) + 0.6 * sqrt(strays) * (1 - to_eye.y);
    // The sun is in the glitter already.
    static const float brightest = 3;
    static const float worth_a_ray = 0.05;
    way = normalize(way);
    return min(share < worth_a_ray ? heaven(way) : mirrored(world + normal * 0.02, way), brightest);
}

WaterLight seenFromAbove(WaterPoint input, Shape shape, float3 to_eye, float far) {
    static const float reach = 24;
    float3 down = refract(-to_eye, shape.normal, bends);
    Hit ground = nothingWithin(reach);
    Ray ray = { input.world + down * 0.01, down };
    traceWorld(ray, ground);

    float3 light = bounced(input.world, float3(0, 1, 0)) + frame.sun_light * saturate(frame.sun_direction.y) * sunlit(input.world, float3(0, 1, 0), input.place.xy);
    Murk water = { sea.color, 0, sea.thickness };
    Murky below = throughMurk(water, light, 0, down.y, ground.far);

    float mirror_share = mirrorShare(shape.normal, to_eye, shape.strays);
    float3 left = below.left * (1 - mirror_share);
    float3 color = below.added * (1 - mirror_share) + mirroredBy(input.world, shape.normal, to_eye, shape.strays, mirror_share) * mirror_share + glitter(shape.normal, to_eye, shape.strays);

    // What is behind already has all the haze in front of it.
    float3 haze = hazy(0, -to_eye, far);
    return { float4(hazy(color, -to_eye, far) - haze * left, 1), float4(left, 1) };
}

/// Above a steep eye there is the sky, pressed together into a bright round window. Around that the surface mirrors what is below.
WaterLight seenFromBelow(WaterPoint input, Shape shape, float3 to_eye, float far) {
    float3 normal = -shape.normal;
    float3 up = refract(-to_eye, normal, 1 / bends);
    bool is_window = any(up != 0);
    // As from above, for the way that the light has outside.
    float mirror_share = is_window ? mirrorShare(-normal, up, 0) : 1;

    static const float reach = 24;
    float3 back = reflect(-to_eye, normal);
    Hit hit = nothingWithin(reach);
    Ray ray = { input.world + back * 0.02, back };
    traceWorld(ray, hit);
    float3 found = hit.far < reach ? lightOf(hit, input.world + back * hit.far + hit.normal * 0.02) : 0;
    Murk water = { sea.color, 0, sea.thickness };
    Murky below = throughMurk(water, openLight(), 0, back.y, hit.far);

    float3 color = (found * below.left + below.added) * mirror_share;
    if (is_window) color += heaven(up) * (1 - mirror_share);
    return { float4(hazy(color, -to_eye, far), 1), float4(0) };
}

[shader("fragment")]
WaterLight waterPixel(WaterPoint input) {
    if (isDry(float3(input.world.x, sea.level - 0.01, input.world.z))) discard;

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    Shape shape = shapeAt(sea, input.rest, reachAt(sea, input.rest));
    return isInMurk(-to_eye) ? seenFromBelow(input, shape, to_eye, far) : seenFromAbove(input, shape, to_eye, far);
}
