// Lights everything solid, once for each pixel, from what the pieces told about it.
import air;
import front;
import lit;
import mirror;
import murk;
import picture;
import shadows;
import weather;

/// The largest number that a picture of light can hold.
static const float farthest = 65504;

/// Whether a piece reads what is behind it, so that a copy is needed. It is pushed to `lightSolid`.
static bool looks_behind = thing != 0;

/// How open a place is to its surroundings, from 0 to 1, for light that comes from everywhere. Along a few lines through the pixel it
/// finds how high things rise on both sides, and what is left between those two horizons is counted exactly (Jimenez and others,
/// "Practical Real-Time Strategies for Accurate Indirect Occlusion", 2016). Nothing farther away than `reach` counts. `turn` is a different
/// number for each pixel.
float openToSurroundings(int2 pixel, float2 pixel_size, float3 position, float3 normal, float reach, float turn) {
    static const int line_count = 2;
    static const int step_count = 4;
    static const float half_turn = 3.14159265;

    int2 size = int2(frame.drawn);
    float3 to_eye = normalize(-position);
    float far = dot(position, frame.forward);
    float radius = min(reach / (far * frame.tan_y) * 0.5 * size.y, 256);
    float sum = 0;
    for (int i = 0; i < line_count; i++) {
        float angle = half_turn * (i + turn) / line_count;
        float2 on_screen = float2(cos(angle), sin(angle));
        float3 along = frame.right * on_screen.x - frame.up * on_screen.y;

        // The normal as it is in the plane of this line and the eye.
        float3 across = normalize(cross(along, to_eye));
        float3 in_plane = normal - across * dot(normal, across);
        float share = length(in_plane);
        float tilt = acos(clamp(dot(in_plane, to_eye) / max(share, 1e-4), -1, 1));
        if (dot(in_plane, along - to_eye * dot(along, to_eye)) < 0) tilt = -tilt;

        // The cosines of the horizons. No light from behind the surface counts, however open it is there.
        float2 lowest = float2(cos(tilt + half_turn / 2), cos(tilt - half_turn / 2));
        float2 horizon = lowest;
        for (int step = 0; step < step_count; step++) {
            float part = (step + frac(turn * 7.31 + step * 0.618)) / step_count;
            float2 offset = on_screen * (part * part * radius + 1.5);
            for (int side = 0; side < 2; side++) {
                int2 there = clamp(int2(pixel + 0.5 + (side == 0 ? offset : -offset)), 0, size - 1);
                float3 to_there = wayThrough((there + 0.5) * pixel_size) * reallyFar(distanceAt(there)) - position;
                float long = length(to_there);
                float near = saturate(2 - 2 * long / reach);
                float height = dot(to_there, to_eye) / max(long, 1e-4);
                horizon[side] = max(horizon[side], lerp(lowest[side], height, near));
            }
        }

        float2 ends = float2(acos(clamp(horizon.x, -1, 1)), -acos(clamp(horizon.y, -1, 1)));
        float2 arcs = (cos(tilt) + 2 * ends * sin(tilt) - cos(2 * ends - tilt)) / 4;
        sum += share * (arcs.x + arcs.y);
    }
    return lerp(saturate(sum / line_count), 1, saturate(far / 40 - 1));
}

/// How many metres of the air in front of a place the sun shines on.
float sunInAir(float3 way, float far, float turn) {
    static const int step_count = 20;

    float light = 0;
    float end = min(far, 45);
    float last = 0;
    for (int i = 0; i < step_count; i++) {
        float here = end * pow((i + turn) / step_count, 1.5);
        InShadowMap there = finestShadowMap(frame.eye + way * here);
        light += (here - last) * lightAtTexel(there.map, (there.place.xy * 0.5 + 0.5) / frame.shadow_texel - 0.5, there.place.z);
        last = here;
    }
    return light * length(way);
}

/// At half size: r is how open a place is to its surroundings, g is how much sunlight the air in front of it holds,
/// and b is how far away it is.
[shader("compute")] [numthreads(8, 8, 1)]
void air(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(frame.drawn);
    if (any(id.xy >= (frame.drawn + 1) / 2)) return;

    int2 pixel = min(int2(id.xy) * 2, size - 1);
    float2 pixel_size = 1 / float2(size);
    float far = distanceAt(pixel);
    float3 way = wayThrough((pixel + 0.5) * pixel_size);
    // Sixteen patterns next to each other, which are blurred together later. Pictures that are gathered each look elsewhere.
    float turn = frac(((id.x & 3) * 4 + (id.y & 3) * 7) / 16.0 + 0.03 + frame.turn);

    float open = 1;
    if (far < 80) {
        float3 normal = seenAt(pixel).normal;
        if (dot(normal, way) > 0) normal = -normal;
        // Hands and whatever is in them shade each other from near by.
        float reach = far > front_ends ? 2.5 : 0.16;
        open = openToSurroundings(pixel, pixel_size, way * reallyFar(far), normal, reach, turn);
    }
    float light = 0;
    if (frame.dust > 0.02) light = sunInAir(way, far, turn);
    images[air_written][id.xy] = float4(open, light, far, 0);
}

/// Where nothing is.
float3 skyAlong(float3 direction) {
    static const float endless = 1000;
    return isInMurk(direction) ? murky(0, direction, endless) : heaven(direction);
}

/// The sunlight that hangs in the air in front of a pixel.
float3 sunBefore(int2 pixel, float along, float3 direction) {
    if (!is_strong || frame.dust <= 0.02) return 0;
    float mist = 0.0022 * frame.dust;
    return frame.sun_light * airAt(pixel, along).sun * mist * (0.35 + 1.2 * pow(saturate(dot(direction, frame.sun_direction) * 0.5 + 0.5), 5));
}

/// What water that stands on something mirrors, and what comes out of it.
float3 throughPuddle(float3 below, Puddle puddle, float3 position, float3 to_eye, Arriving here) {
    static const float straight = 0.02;
    static const float rough = 0.06;

    float shows = (straight + (1 - straight) * grazing(puddle.normal, to_eye)) * puddle.share;
    // Not worth a ray where so little of it would be seen. On wet stones that is sooner than in a still puddle.
    float least = lerp(0.06, 0.018, smoothstep(0.75, 1, puddle.share));
    shows *= smoothstep(least, 2 * least, shows);
    if (shows <= 0) return below;

    float3 way = reflect(-to_eye, puddle.normal);
    way.y = abs(way.y);
    float3 shown = is_strong ? mirrored(position + puddle.normal * 0.02, way) : mirroredRoughly(here.around, way);
    if (frame.sun_direction.y > 0) {
        float3 glitter = 3.14159 * shine(puddle.normal, to_eye, frame.sun_direction, rough, straight) * saturate(dot(puddle.normal, frame.sun_direction));
        below += glitter * puddle.share * frame.sun_light * here.sun;
    }
    return below * (1 - shows) + shown * shows;
}

/// What arrives at pixels that lie together on one surface. A weak card finds it out for one of them, in each picture for another one, and
/// lights each with its own colour and bumps (as Michal Drobot, "Software-Based Variable Rate Shading in Call of Duty: Modern Warfare", 2020,
/// which goes much further).
struct Together {
    bool are_alike;
    /// Whether any of them is turned to the sun.
    bool meet_sun;
    bool is_known = false;
    Arriving arriving;

    [mutating] float3 lightOn(Seen seen, float3 position, float3 to_eye) {
        if (!is_known) arriving = arrivingAt(seen, position, to_eye, are_alike ? meet_sun : canMeetSun(seen));
        is_known = are_alike;
        return lightFrom(seen, to_eye, arriving);
    }
};

static const int2 four[4] = { int2(0, 0), int2(1, 1), int2(1, 0), int2(0, 1) };

Together togetherFrom(int2 first) {
    static const float most_farther = 1.05;
    static const float least_turned = 0.9;

    Together all = { true, false };
    float3 normal = 0;
    uint nature = 0;
    float nearest = farthest;
    float last = 0;
    [loop] for (int i = 0; i < 4; i++) {
        int2 pixel = min(first + four[i], int2(frame.drawn) - 1);
        Seen seen = seenAt(pixel);
        if (i == 0) {
            normal = seen.normal;
            nature = seen.nature;
        }
        float far = distanceAt(pixel);
        nearest = min(nearest, far);
        last = max(last, far);
        all.are_alike = all.are_alike && seen.nature == nature && (grows(seen) || dot(seen.normal, normal) > least_turned);
        all.meet_sun = all.meet_sun || canMeetSun(seen);
    }
    all.are_alike = all.are_alike && last < nearest * most_farther;
    return all;
}

/// Light on something that the weather has reached.
float3 lightInWeather(Seen seen, float3 position, float3 to_eye, float along, inout Together together) {
    // What is held right before the eye only seems to be somewhere else, and no snow stays on it.
    bool is_in_front = along <= front_ends;
    float pixel_size = along * frame.tan_y * 2 / frame.drawn.y;
    Puddle puddle = weathered(seen, is_in_front ? frame.eye : position, pixel_size, is_in_front);
    float3 light = together.lightOn(seen, position, to_eye);
    return puddle.share > 0.01 ? throughPuddle(light, puddle, position, to_eye, together.arriving) : light;
}

float3 colorAt(int2 pixel, inout Together together) {
    float3 way = wayThrough((pixel + 0.5) / float2(frame.drawn));
    float3 direction = normalize(way);
    float along = distanceAt(pixel);
    float3 in_air = sunBefore(pixel, along, direction);
    if (textures[depth].Load(int3(pixel, 0)).r == 0) return skyAlong(direction) + in_air;

    float far = along * length(way);
    Seen seen = seenAt(pixel);

    // Corners get little light from around, but sunlight and lamps reach them all the same.
    float open = is_strong ? airAt(pixel, along).open : 1;
    if (seen.nature == shining) {
        float3 light = textures[hdr].Load(int3(pixel, 0)).rgb * lerp(1, open, seen.share);
        return hazy(light, direction, far) + in_air;
    }
    // What grows knows how it stands among its neighbours, so they must not count twice.
    seen.open = grows(seen) ? min(seen.open, open) : seen.open * open;
    float3 position = frame.eye + way * along;
    float3 light = frame.weather.is_there != 0 ? lightInWeather(seen, position, -direction, along, together)
        : together.lightOn(seen, position, -direction);
    return hazy(light, direction, far) + in_air;
}

void lightPixel(int2 pixel, inout Together together) {
    float3 color = colorAt(pixel, together);
    images[hdr_written][pixel] = float4(color, 1);
    // Something clear that hides itself writes over the depth, so whoever looks behind it finds the distance here.
    if (looks_behind) images[behind_written][pixel] = float4(color, min(distanceAt(pixel), farthest));
}

/// Of a strong card each thread lights one pixel, of a weak one four.
[shader("compute")] [numthreads(8, 8, 1)]
void lightSolid(uint3 id : SV_DispatchThreadID) {
    int2 first = int2(id.xy) * (is_strong ? 1 : 2);
    if (any(first >= int2(frame.drawn))) return;

    if (is_strong) {
        Together alone = { false, false };
        lightPixel(first, alone);
        return;
    }
    Together together = togetherFrom(first);
    // Four copies of all that light needs would not fit into a weak card.
    [loop] for (uint i = 0; i < 4; i++) lightPixel(min(first + four[(i + frame.tick) & 3], int2(frame.drawn) - 1), together);
}
