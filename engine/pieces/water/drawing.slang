// Water: its waves, what shines through it, what it mirrors, and the wet sand that it leaves behind.
import behind;
import heights;
import lit;
import mirror;
import moving;
import murk;
import noise;
import seen;
import water.calm;
import water.coast;
import water.foam;
import water.squares;
import water.surface;
import water.wakes;
import weather;
import world;

static Sea sea = *(Sea*)frame.pieces[water_place];

/// How light bends from air into water, and the share of it that water mirrors when seen from straight above.
static const float bends = 0.75;
static const float least_mirrored = 0.02;

/// What wet ground sends back of the light that it would send back when dry.
static const float wet_color = 0.5;

[shader("compute")] [numthreads(square_pixels_at_once, 1, 1)]
void waterSquares(uint3 id : SV_DispatchThreadID) {
    workOut(sea, id.y, id.x);
}

[shader("compute")] [numthreads(8, 8, 1)]
void waterWakes(uint3 id : SV_DispatchThreadID, uint3 tile : SV_GroupID, uint thread : SV_GroupIndex) {
    addUp(sea, id.xy, tile.xy, thread);
}

[shader("compute")] [numthreads(8, 8, 1)]
void waterCalm(uint3 id : SV_DispatchThreadID) {
    sea.calm[id.y * calm_side + id.x] = mirroredByCalm(sea, id.xy);
}

struct WaterPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    /// Where this water would be without waves.
    float2 rest : REST;
    /// How high the waves of the open sea lift it, and the foam from those that broke.
    float2 open : OPEN;
    /// See `CoastPoint`, and which way waves run here.
    float4 coast : COAST;
    float2 onward : ONWARD;
    nointerpolation uint body : BODY;
};

/// Toward the far edge of a patch every second line of quads moves onto the one before it. Nothing lies outside of its water.
float2 restingPoint(Patch patch, Body body, uint vertex, out float quad) {
    static const float2 corners[6] = {
        float2(0, 0), float2(1, 0), float2(1, 1),
        float2(0, 0), float2(1, 1), float2(0, 1),
    };
    uint number = vertex / 6;
    float2 line = float2(number % patch_quads, number / patch_quads) + corners[vertex % 6];
    quad = patch.side / patch_quads;

    float2 place = patch.corner + line * quad;
    float far = length(float3(place.x, levelAt(body, place), place.y) - frame.eye) / patch.side;
    float merged = saturate((far - (2 * patch_distance - 0.45)) / 0.4);
    float2 odd = frac(line * 0.5) * 2;
    place -= odd * merged * quad;
    quad *= 1 + merged;
    return clamp(place, body.low, body.high);
}

/// Whether a wave can have been on the sand here.
bool isBeach(Body body, float depth) {
    return body.is_sea != 0 && frame.heights_side > 0 && depth < 1.5;
}

/// On a beach the surface lies on the sand, as far as waves have made it wet. Where none gets, it stays hidden in the ground.
float3 onGround(Body body, float3 world) {
    static const float above_ground = 0.008;
    float highest = levelAt(body, world.xz) + sea.breaker_height;
    float ground = groundAt(world.xz).height;
    return float3(world.x, max(world.y, min(ground + above_ground, highest)), world.z);
}

/// Small waves break without foam.
float whiteCaps() {
    static const float high_enough = 0.3;
    return saturate(sea.wave_height / high_enough);
}

/// 0 at the sides of a pool, where water only goes up and down.
float awayFromSides(Body body, float2 place) {
    static const float moves_freely = 0.5;
    float2 to_side = min(place - body.low, body.high - place);
    return saturate(min(to_side.x, to_side.y) / moves_freely);
}

[shader("vertex")]
WaterPoint waterVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    WaterPoint output;
    float quad;
    Patch patch = sea.patches[which];
    Body body = sea.bodies[patch.body];
    output.body = patch.body;
    output.rest = restingPoint(patch, body, vertex, quad);

    CoastHere coast = coastOf(sea, body, output.rest);
    output.coast = float4(coast.point.depth, coast.point.arrival, coast.point.share, coast.point.chance);
    output.onward = coast.onward;
    float4 moved = movedBy(sea, output.rest, quad) * openShare(sea, coast.point);
    moved.xz *= awayFromSides(body, output.rest);
    output.open = float2(moved.y, moved.w * whiteCaps());
    float lifted = breakerHeight(breakerOf(sea, body, coast.point)) + wakeAt(sea, output.rest, coast.point.depth).height;
    output.world = float3(output.rest.x, levelAt(body, output.rest) + lifted, output.rest.y) + moved.xyz;
    bool is_beach = isBeach(body, coast.point.depth);
    if (is_beach) output.world = onGround(body, output.world);

    output.place = mul(frame.view, float4(output.world, 1));
    // A little nearer than it is, so that it lies over the sand and not in it.
    if (is_beach) output.place.z *= 1.002 + 0.015 / output.place.w;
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

struct Mirrored {
    float3 color;
    /// Whether the air between it and the eye is in the colour already.
    bool has_air;
};

/// What the picture shows of whatever stands around the water, and what calm water would mirror where the picture does not know.
Mirrored mirroredBy(float3 world, float2 pixel, float3 normal, float3 to_eye, float strays, float share) {
    float3 way = reflect(-to_eye, normal);
    // Whatever looks away from the eye is hidden behind what looks at it, so more of the higher sky is seen.
    way.y = max(way.y, 0.01) + 0.6 * sqrt(strays) * (1 - to_eye.y);
    // The sun is in the glitter already.
    static const float brightest = 3;
    static const float worth_a_look = 0.05;
    way = normalize(way);
    Found found = { Met.unknown, float3(0) };
    if (share > worth_a_look) found = seenInPicture(world + normal * 0.02, way, hash(float3(pixel, 0)));
    if (found.met == Met.something) return { min(found.color, brightest), true };

    float3 sky = heaven(way);
    return { min(found.met == Met.nothing ? sky : lookedUp(sea, way, sky), brightest), false };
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

/// Uneven sand, so that no edge of the water is a smooth line.
float unevenSand(float2 place, float pixel_size) {
    return (softNoise(place * 0.7, pixel_size * 0.7) - 0.5) * 0.045 + (softNoise(place * 3.1, pixel_size * 3.1) - 0.5) * 0.014;
}

/// What small bubbles just below the surface send back: white light that went through some water.
float3 milkColor(Body body) {
    static const float through = 1.5;
    return 0.42 * exp(-body.thickness * through) + 0.35 * body.color;
}

/// Water that rises and falls along something foams: a pier, a rock, a crate, a swimmer. The picture shows where something lies right
/// behind the surface, although the ground is far below.
float washing(float3 world, float2 pixel, CoastPoint coast) {
    static const float wide = 0.55;
    static const float deep_enough = 0.8;
    float near_it = smoothstep(wide, 0.05, length(behindPixel(pixel).position - world));
    float moves = saturate(sea.wave_height * openShare(sea, coast) * 2);
    return 0.75 * near_it * moves * smoothstep(deep_enough * 0.5, deep_enough, coast.depth);
}

float4 seenFromAbove(Body body, WaterPoint input, float3 to_eye, float far) {
    CoastPoint coast = { input.coast.x, input.coast.y, input.coast.z, input.coast.w };
    float pixel_size = max(length(ddx(input.rest)), length(ddy(input.rest)));
    Breaker breaker = breakerOf(sea, body, coast);

    // Less than 0 where the sand is higher than the water at this moment.
    float film = 1000;
    Beach beach = { 1, 1, 0, 0 };
    float3 sand_normal = float3(0, 1, 0);
    if (isBeach(body, coast.depth)) {
        Ground ground = groundAt(input.world.xz);
        float over_level = ground.height - levelAt(body, input.world.xz) + unevenSand(input.world.xz, pixel_size);
        film = breakerHeight(breaker) + input.open.x - over_level;
        beach = beachAt(sea, coast, over_level - input.open.x);
        sand_normal = groundNormal(ground.slope);
    }

    Shape shape = shapeAt(sea, input.rest, openShare(sea, coast));
    Wake wake = wakeAt(sea, input.rest, coast.depth);
    float2 slope = shape.slope + wake.slope - input.onward * breakerShape(breaker).y * breaker.height;
    if (frame.weather.rain > 0 && isUnderOpenSky(input.world + float3(0, 0.3, 0))) slope += rainOnWater(input.rest, pixel_size);
    float3 water_normal = normalize(float3(-slope.x, 1, -slope.y));
    // A thin film lies as flat as the sand below it.
    float3 normal = normalize(lerp(sand_normal, water_normal, smoothstep(0, 0.08, film)));

    float3 up = float3(0, 1, 0);
    float3 sun = frame.sun_light * sunlit(input.world, up, input.place.xy);
    float3 sky_light = bounced(input.world, up);
    float3 light = sky_light + sun * saturate(frame.sun_direction.y);

    float3 down = refract(-to_eye, normal, bends);
    Behind ground = bentBehind(input.world, input.place.xy, down, far, max(coast.depth, 0.02));
    float deepest = min(max(coast.depth, 0) + breaker.height + 0.1, max(film, 0));
    float way = min(length(ground.position - input.world), 1.3 * deepest / max(-down.y, 0.1));
    Murk water = { body.color, 0, body.thickness };
    Murky below = throughMurk(water, light, 0, down.y, way);
    float broken = body.is_sea != 0 ? breakerFoam(sea, coast, beach) : 0;
    float milk = milkOf(max(wake.air, 0.7 * broken * smoothstep(0.02, 0.2, film)), input.rest, pixel_size);
    below.added = lerp(below.added, milkColor(body) * light, milk);
    below.left *= 1 - milk;

    float mirrors = film > 0 ? 1 : beach.shiny;
    float mirror_share = mirrorShare(normal, to_eye, shape.strays) * mirrors;
    float3 left = below.left * (1 - mirror_share);
    float3 color = below.added * (1 - mirror_share);
    Mirrored mirror = { float3(0), false };
    if (mirrors > 0.01) {
        mirror = mirroredBy(input.world, input.place.xy, normal, to_eye, shape.strays, mirror_share);
        if (!mirror.has_air) color += mirror.color * mirror_share;
        color += glitter(normal, to_eye, shape.strays) * mirrors;
    }

    float2 carried = input.rest - carriedBy(breaker, input.onward);
    float much = max(max(input.open.y, foamOf(wake.air)), broken);
    much = max(much, washing(input.world, input.place.xy, coast));
    Foam foam = foamAt(sea, carried, much, pixel_size);
    if (foam.cover > 0) {
        float3 foam_normal = bumped(input.world, normal, foam.thick * foam.cover * 0.02);
        float3 foam_color = 0.72 * (sky_light + sun * saturate(dot(foam_normal, frame.sun_direction))) * lerp(0.6, 1, foam.thick) * lerp(0.7, 1.25, foam.bubble);
        color = lerp(color, foam_color, foam.cover);
        left *= 1 - foam.cover;
        mirror_share *= 1 - foam.cover;
    }

    // What is behind already has all the haze in front of it, and so has what the picture mirrors.
    float3 haze = hazy(0, -to_eye, far);
    float3 behind_it = ground.color * lerp(1, wet_color, film > 0 ? 1 : beach.wet);
    float3 lit = hazy(color, -to_eye, far) + (behind_it - haze) * left;
    if (mirror.has_air) lit += (mirror.color - haze) * mirror_share;
    return float4(lit, 1);
}

/// Above a steep eye there is the sky, pressed together into a bright round window. Around that the surface mirrors what is below.
float4 seenFromBelow(Body body, WaterPoint input, float3 to_eye, float far) {
    CoastPoint coast = { input.coast.x, input.coast.y, input.coast.z, input.coast.w };
    Breaker breaker = breakerOf(sea, body, coast);
    float2 slope = shapeAt(sea, input.rest, openShare(sea, coast)).slope + wakeAt(sea, input.rest, coast.depth).slope - input.onward * breakerShape(breaker).y * breaker.height;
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
    Murk water = { body.color, 0, body.thickness };
    Murky below = throughMurk(water, openLight(), 0, back.y, hit.far);

    float3 color = (found * below.left + below.added) * mirror_share;
    if (is_window) color += heaven(up) * (1 - mirror_share);
    return float4(hazy(color, -to_eye, far), 1);
}

[shader("fragment")]
Clear waterPixel(WaterPoint input) {
    Body body = sea.bodies[input.body];
    if (isDry(float3(input.world.x, levelAt(body, input.world.xz) - 0.01, input.world.z))) discard;

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    float4 light = isInMurk(-to_eye) ? seenFromBelow(body, input, to_eye, far) : seenFromAbove(body, input, to_eye, far);
    return clearOf(light, changing);
}
