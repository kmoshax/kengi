// Water: its waves, what shines through it, what it mirrors, and the wet sand that it leaves behind.
import behind;
import heights;
import lit;
import mirror;
import murk;
import noise;
import water.coast;
import water.foam;
import water.squares;
import water.surface;
import world;

static Sea sea = *(Sea*)frame.pieces[water_place];

/// How light bends from air into water, and the share of it that water mirrors when seen from straight above.
static const float bends = 0.75;
static const float least_mirrored = 0.02;

/// What wet ground sends back of the light that it would send back when dry.
static const float wet_color = 0.5;

[shader("compute")] [numthreads(64, 1, 1)]
void waterSquares(uint3 id : SV_DispatchThreadID) {
    workOut(sea, id.y, id.x);
}

struct WaterPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// Where this water would be without waves.
    float2 rest : REST;
    /// How deep it is at this moment, and less than 0 where a beach is higher.
    float film : FILM;
    /// Foam from waves that broke far out.
    float foam : FOAM;
    /// See `CoastPoint`, and which way waves run here.
    float4 coast : COAST;
    float2 onward : ONWARD;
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

/// On a beach the surface lies on the sand, as far as waves have made it wet.
float3 onGround(float3 world, inout float film) {
    static const float above_ground = 0.008;
    bool has_ground = frame.heights_side > 0;
    if (!has_ground) return world;

    float ground = groundAt(world.xz).height;
    film = world.y - ground;
    // Where nothing gets, it stays hidden in the ground.
    float highest = sea.level + sea.breaker_height;
    return float3(world.x, max(world.y, min(ground + above_ground, highest)), world.z);
}

[shader("vertex")]
WaterPoint waterVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    WaterPoint output;
    float quad;
    output.rest = restingPoint(sea.patches[which], vertex, quad);

    CoastHere coast = coastAt(sea, output.rest);
    output.coast = float4(coast.point.depth, coast.point.arrival, coast.point.share, coast.point.chance);
    output.onward = coast.onward;
    float4 moved = movedBy(sea, output.rest, quad) * openShare(sea, coast.point);
    output.foam = moved.w;
    output.world = float3(output.rest.x, sea.level + breakerHeight(breakerAt(sea, coast.point)), output.rest.y) + moved.xyz;
    output.film = 1000;
    output.world = onGround(output.world, output.film);

    output.place = mul(frame.view, float4(output.world, 1));
    // A little nearer than it is, so that it lies over the sand and not in it.
    output.place.z *= 1.002 + 0.015 / output.place.w;
    return output;
}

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

/// The way from one pixel to another, shorter where it would leave the picture.
float2 stayInside(float2 from, float2 way) {
    float2 room = select(way > 0, float2(frame.drawn) - from, from) * 0.8;
    float2 share = room / max(abs(way), 1e-3);
    return from + way * saturate(min(share.x, share.y));
}

/// What is seen through the surface, bent by it. `depth` is a first guess of how deep the water is.
Behind bentBehind(float3 world, float2 pixel, float3 down, float far, float depth) {
    Behind seen = behindPixel(pixel);
    for (int i = 0; i < 3; i++) {
        float3 meets = world + down * min(depth / max(-down.y, 0.1), 40);
        Behind bent = behindPixel(stayInside(pixel, pixelOf(meets) - pixel));
        // Something in front of the water is not behind it. Then the ground must be nearer to the surface.
        bool is_behind = length(bent.position - frame.eye) > far && bent.position.y < world.y;
        if (is_behind) seen = bent;
        depth = is_behind ? world.y - bent.position.y : depth * 0.4;
    }
    return seen;
}

float4 seenFromAbove(WaterPoint input, float3 to_eye, float far) {
    CoastPoint coast = { input.coast.x, input.coast.y, input.coast.z, input.coast.w };
    Breaker breaker = breakerAt(sea, coast);
    Shape shape = shapeAt(sea, input.rest, openShare(sea, coast));
    float2 slope = shape.slope - input.onward * breakerShape(breaker).y * breaker.height;
    float calm = saturate(input.film / 0.05);
    float3 normal = normalize(float3(-slope.x * calm, 1, -slope.y * calm));

    float3 up = float3(0, 1, 0);
    float3 sun = frame.sun_light * sunlit(input.world, up, input.place.xy);
    float3 sky_light = bounced(input.world, up);
    float3 light = sky_light + sun * saturate(frame.sun_direction.y);

    float3 down = refract(-to_eye, normal, bends);
    Behind ground = bentBehind(input.world, input.place.xy, down, far, max(coast.depth, 0.02));
    float deepest = min(max(coast.depth, 0) + breaker.height + 0.1, input.film);
    float way = min(length(ground.position - input.world), 1.3 * deepest / max(-down.y, 0.1));
    Murk water = { sea.color, 0, sea.thickness };
    Murky below = throughMurk(water, light, 0, down.y, way);

    float mirror_share = mirrorShare(normal, to_eye, shape.strays);
    float3 left = below.left * (1 - mirror_share);
    float3 color = below.added * (1 - mirror_share) + mirroredBy(input.world, normal, to_eye, shape.strays, mirror_share) * mirror_share + glitter(normal, to_eye, shape.strays);

    float2 lace = input.rest - carriedBy(breaker, input.onward);
    float pixel_size = max(length(ddx(input.rest)), length(ddy(input.rest)));
    float white = foamAt(sea, lace, max(input.foam, breakerFoam(breaker, input.film)), pixel_size);
    float3 foam = 0.8 * (sky_light + sun * saturate(dot(normal, frame.sun_direction)));
    color = lerp(color, foam, white);
    left *= 1 - white;

    // What is behind already has all the haze in front of it.
    float3 haze = hazy(0, -to_eye, far);
    return float4(hazy(color, -to_eye, far) + (ground.color * wet_color - haze) * left, 1);
}

/// Sand that a wave has left is dark, and mirrors as long as it is wet.
float4 wetSand(WaterPoint input, float3 to_eye, float far) {
    Behind sand = behindPixel(input.place.xy);
    float wet = smoothstep(sea.breaker_height * 0.75, sea.breaker_height * 0.3, input.world.y - sea.level);
    float3 normal = groundNormal(groundAt(input.world.xz).slope);
    static const float strays = 0.004;
    float mirror_share = mirrorShare(normal, to_eye, strays) * wet;
    float3 color = mirroredBy(input.world, normal, to_eye, strays, mirror_share) * mirror_share + glitter(normal, to_eye, 0.01) * wet;
    return float4(color + sand.color * lerp(1, wet_color, wet) * (1 - mirror_share), 1);
}

/// Above a steep eye there is the sky, pressed together into a bright round window. Around that the surface mirrors what is below.
float4 seenFromBelow(WaterPoint input, float3 to_eye, float far) {
    CoastPoint coast = { input.coast.x, input.coast.y, input.coast.z, input.coast.w };
    Breaker breaker = breakerAt(sea, coast);
    float2 slope = shapeAt(sea, input.rest, openShare(sea, coast)).slope - input.onward * breakerShape(breaker).y * breaker.height;
    float3 normal = -normalize(float3(-slope.x, 1, -slope.y));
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
    return float4(hazy(color, -to_eye, far), 1);
}

[shader("fragment")]
float4 waterPixel(WaterPoint input) : SV_Target {
    if (isDry(float3(input.world.x, sea.level - 0.01, input.world.z))) discard;

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    if (isInMurk(-to_eye)) return seenFromBelow(input, to_eye, far);
    return input.film > 0 ? seenFromAbove(input, to_eye, far) : wetSand(input, to_eye, far);
}
