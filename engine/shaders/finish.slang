// From light to the colours of the screen: glow, brightness, and film colours.
import film;
import noise;
import picture;
import spline;

/// Which of the pictures of what shines is made.
static uint glow_level = thing;

/// All light that comes to a place in the picture.
float3 lightThrough(float2 uv) {
    return fromMild(textures[gathered_read + gathered_now].SampleLevel(smooth, uv, 0).rgb);
}

float3 readBetweenPixels(int which, float2 position, float2 size) {
    return textures[which].SampleLevel(smooth, (position + 0.5) / size, 0).rgb;
}

/// A small picture made large without showing its squares.
float3 enlarged(int which, float2 uv) {
    if (!is_strong) return textures[which].SampleLevel(smooth, uv, 0).rgb;

    uint width, height;
    textures[which].GetDimensions(width, height);
    float2 size = float2(width, height);

    TwoReads across = readsAt(uv.x * width - 0.5);
    TwoReads down = readsAt(uv.y * height - 0.5);
    float3 color = 0;
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 2; x++) color += readBetweenPixels(which, float2(across.at[x], down.at[y]), size) * across.weight[x] * down.weight[y];
    }
    return color;
}

static const int sample_count = is_strong ? 1024 : 192;

/// Places spread evenly over the picture, by steps of the golden ratio. The middle matters most.
float2 samplePlace(int number) {
    return float2((number + 0.5) / sample_count, frac(number * 0.61803399)) * 0.8 + 0.1;
}

// Each part of the picture is brought a little nearer to the average, so that one sees a dark room and what is outside of its window. What
// belongs to an edge is kept, because an area knows its bright and its dark things apart (Jiawen Chen, Sylvain Paris and Fredo Durand,
// "Real-time Edge-Aware Image Processing with the Bilateral Grid", 2007).

/// Steps of twice as much light, from the darkest that is told apart.
static const float darkest_step = -14;
static const float steps_in_one = 1.2;

uint areaIndex(int3 area) {
    return area.x + area_columns * (area.y + area_rows * area.z);
}

float stepsOf(float3 light) {
    return log2(max(brightness(light), exp2(darkest_step)));
}

/// Between which of the brightnesses that an area tells apart this one is.
float levelOf(float steps) {
    return clamp((steps - darkest_step) * steps_in_one, 0, area_steps - 1.001);
}

/// A weak card looks at every fourth area in each picture. What is around a place changes slowly.
bool hasTurn(uint2 area) {
    if (is_strong || frame.before.is_known == 0) return true;
    return (area.x + 2 * area.y + frame.tick) % 4 == 0;
}

[shader("compute")] [numthreads(8, 8, 1)]
void sortLight(uint3 id : SV_DispatchThreadID) {
    if (id.x >= area_columns || id.y >= area_rows || !hasTurn(id.xy)) return;

    float2 found[area_steps];
    for (int i = 0; i < area_steps; i++) found[i] = 0;

    static const int reads = is_strong ? 12 : 8;
    for (int i = 0; i < reads * reads; i++) {
        float2 inside = (float2(i % reads, i / reads) + 0.5) / reads;
        float steps = stepsOf(textures[glow_read].SampleLevel(smooth, (id.xy + inside) / float2(area_columns, area_rows), 0).rgb);
        float level = levelOf(steps);
        int below = int(level);
        found[below] += float2(1, steps) * (1 - frac(level));
        found[below + 1] += float2(1, steps) * frac(level);
    }
    for (int i = 0; i < area_steps; i++) frame.adapted.areas[areaIndex(int3(id.xy, i))] = found[i];
}

[shader("compute")] [numthreads(8, 8, 1)]
void mixAreas(uint3 id : SV_DispatchThreadID) {
    if (id.x >= area_columns || id.y >= area_rows || !hasTurn(id.xy)) return;

    static const int3 last = int3(area_columns, area_rows, area_steps) - 1;
    for (int level = 0; level < area_steps; level++) {
        float2 sum = 0;
        static const int reach = is_strong ? 2 : 1;
        static const int wide = 2 * reach + 1;
        for (int i = 0; i < wide * wide * 3; i++) {
            int3 offset = int3(i % wide, i / wide % wide, i / (wide * wide)) - int3(reach, reach, 1);
            int3 area = int3(id.xy, level) + offset;
            if (any(area < 0) || any(area > last)) continue;
            sum += frame.adapted.areas[areaIndex(area)] * exp(-dot(offset, offset) * 0.4);
        }
        frame.adapted.around[areaIndex(int3(id.xy, level))] = sum;
    }
}

/// How bright it is around here on average, among what is about as bright as this.
float stepsAround(float2 uv, float steps) {
    float3 place = clamp(float3(uv * float2(area_columns, area_rows) - 0.5, levelOf(steps)), 0, float3(area_columns, area_rows, area_steps) - 1.001);
    int3 base = int3(place);
    float3 inside = smoothstep(0, 1, place - base);

    float2 sum = 0;
    for (int i = 0; i < 8; i++) {
        int3 offset = int3(i & 1, i >> 1 & 1, i >> 2);
        float3 share = lerp(1 - inside, inside, offset);
        sum += frame.adapted.around[areaIndex(base + offset)] * share.x * share.y * share.z;
    }
    return sum.x > 1e-3 ? sum.y / sum.x : steps;
}

/// What the eye makes of the light at a place: how much of it it takes in. Shade beside sunlight is two or three steps darker and stays so,
/// as in a photograph. Only what is darker than that, such as a room seen from the street, is lifted.
float takenIn(float3 light, float2 uv) {
    static const float shade = 2;
    static const float lifted = 0.45;
    static const float held_back = 0.15;
    static const float most = 3;

    float away = frame.adapted.average - stepsAround(uv, stepsOf(light));
    float change = away > 0 ? min(max(away - shade, 0) * lifted, most) : max(away * held_back, -most);
    return frame.adapted.exposure * exp2(change);
}

/// Who meets a white field with the usual light gets a gray one, so photographers give snow about one step more. Rooms are not full of it,
/// and darker than the snow outside.
float forSnow(float average) {
    static const float more_steps = 1;
    float snow_light = 0.6 * brightness(frame.weather.cover);
    return exp2(more_steps * frame.weather.white * saturate(average / max(snow_light, 1e-4)));
}

/// What was seen at some places of the picture: how bright they are, in steps of twice as much, and how many are shown only white or only
/// black.
struct Looked {
    float steps;
    float burnt;
    float black;
};

static const uint looking_together = 64;
groupshared Looked looked[looking_together];

Looked lookAt(float2 place) {
    float3 light = lightThrough(place);
    Looked one = { log2(clamp(brightness(light), 0.002, 8)), 0, 0 };
    if (frame.broken == nullptr || frame.adapted.exposure <= 0) return one;

    float shown = brightness(film(light * takenIn(light, place)));
    one.burnt = shown > 0.9 ? 1 : 0;
    one.black = shown < 0.001 ? 1 : 0;
    return one;
}

/// An eye opens and closes slowly, and only so far that shade stays darker than sunlight. Whoever suddenly looks at something else has
/// eyes that are used to it already.
void adaptTo(float average) {
    /// How bright an open landscape is by day, and how much light the film then gets.
    static const float usual = 0.4;
    static const float usual_light = 0.6;
    /// Streets in the shade are so many steps darker than that by day. Whatever is darker still is a room, or night, and has to look so.
    static const float shade = 2;
    /// Of the difference, 1 would take away all.
    static const float share_by_day = 0.8;
    static const float share_in_dark = 0.5;

    float darker = log2(usual) - average;
    float opened = share_by_day * min(darker, shade) + share_in_dark * max(darker - shade, 0);
    float wanted = usual_light * exp2(opened) * forSnow(exp2(average));
    float before = frame.adapted.exposure;
    float seconds = clamp(frame.time - frame.adapted.time, 0, 0.1);
    bool is_used_to_it = before <= 0 || frame.before.is_known == 0;
    float part = is_used_to_it ? 1 : 1 - exp(-seconds * (wanted < before ? 5 : 1.2));
    frame.adapted.exposure = is_used_to_it ? wanted : before * pow(wanted / before, part);
    frame.adapted.average = lerp(frame.adapted.average, average, part);
    frame.adapted.time = frame.time;
}

/// Many threads look at a few places each. If one looked at all of them, the whole GPU would wait for it.
[shader("compute")] [numthreads(looking_together, 1, 1)]
void adapt(uint thread : SV_GroupIndex) {
    Looked own = {};
    for (int i = thread; i < sample_count; i += looking_together) {
        Looked one = lookAt(samplePlace(i));
        own.steps += one.steps;
        own.burnt += one.burnt;
        own.black += one.black;
    }
    looked[thread] = own;
    GroupMemoryBarrierWithGroupSync();
    if (thread != 0) return;

    Looked all = {};
    for (uint i = 0; i < looking_together; i++) {
        all.steps += looked[i].steps / sample_count;
        all.burnt += looked[i].burnt / sample_count;
        all.black += looked[i].black / sample_count;
    }
    adaptTo(all.steps);
    if (frame.broken == nullptr) return;
    frame.broken.burnt = all.burnt;
    frame.broken.black = all.black;
}

/// What shines spreads a little, as in an eye or a lens. Each picture is a quarter the size of the one before.
[shader("compute")] [numthreads(8, 8, 1)]
void glow(uint3 id : SV_DispatchThreadID) {
    uint level = glow_level;
    uint width, height;
    images[glow_written + level].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    int from = level == 0 ? gathered_read + gathered_now : glow_read + level - 1;
    uint from_width, from_height;
    textures[from].GetDimensions(from_width, from_height);
    float2 from_pixel = 1 / float2(from_width, from_height);
    float2 uv = (id.xy + 0.5) * 4 * from_pixel;

    float3 sum = 0;
    float total = 0;
    int reach = is_strong ? 2 : 1;
    float apart = is_strong ? 1.6 : 2;
    for (int y = -reach; y <= reach; y++) {
        for (int x = -reach; x <= reach; x++) {
            float2 offset = float2(x, y) * apart;
            float3 color = textures[from].SampleLevel(smooth, uv + offset * from_pixel, 0).rgb;
            if (level == 0) color = fromMild(color);
            // One very bright dot must not flicker over half the picture.
            float weight = exp(-dot(offset, offset) * 0.16) / (level == 0 ? 1 + dot(color, float3(0.2, 0.7, 0.1)) * 0.25 : 1);
            sum += min(color, 60) * weight;
            total += weight;
        }
    }
    images[glow_written + level][id.xy] = float4(sum / total, 1);
}

/// Gives edges back the sharpness that they lost while many pictures were put together, without going past their surroundings.
float3 sharpened(int2 pixel, int2 size) {
    // `enlarge` does it when the picture is made larger.
    if (size.y < int(frame.picture.y)) return fromMild(textures[gathered_read + gathered_now].Load(int3(pixel, 0)).rgb);

    static const float strength = 0.35;
    static const int2 ways[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
    int from = gathered_read + gathered_now;
    float3 color = textures[from].Load(int3(pixel, 0)).rgb;
    float3 low = color;
    float3 high = color;
    float3 sum = 0;
    for (int i = 0; i < 4; i++) {
        float3 neighbour = textures[from].Load(int3(clamp(pixel + ways[i], 0, size - 1), 0)).rgb;
        low = min(low, neighbour);
        high = max(high, neighbour);
        sum += neighbour;
    }
    return fromMild(clamp(color + (color - sum / 4) * strength, low, high));
}

/// How much of the light at a place is glow, and not from there.
static const float glow_share = 0.055;

float3 glowAt(float2 uv) {
    return textures[glow_read].SampleLevel(smooth, uv, 0).rgb * 0.45 + enlarged(glow_read + 1, uv) * 0.33 + enlarged(glow_read + 2, uv) * 0.22;
}

/// What falls passes by so quickly that each picture shows other drops, so it comes to all others only here.
float3 behindFalling(float3 color, float2 uv) {
    float2 size;
    textures[falling_read].GetDimensions(size.x, size.y);
    float2 last = float2(frame.drawn) - 0.5;
    float4 falling = textures[falling_read].SampleLevel(smooth, min(uv * float2(frame.drawn), last) / size, 0);
    return color * (1 - falling.a) + falling.rgb;
}

/// As if the eye looked at something else. The pictures that make things glow are blurred already.
float3 blurred(float3 color, float2 uv) {
    float3 out_of_focus = color;
    for (int i = 0; i < 3; i++) out_of_focus = lerp(out_of_focus, enlarged(glow_read + i, uv), saturate(frame.lens.blur * 3 - i));
    return out_of_focus;
}

/// From an amount of light to the number a screen wants for it (sRGB).
float3 forScreen(float3 color) {
    return select(color <= 0.0031308, color * 12.92, 1.055 * pow(color, 1 / 2.4) - 0.055);
}

/// What changes so little from one pixel to the next that some of them can share it.
struct Around {
    float3 glow;
    float taken_in;
};

void finishPixel(int2 pixel, float2 size, float3 color, Around around) {
    float2 uv = (pixel + 0.5) / size;
    color = lerp(color, around.glow, glow_share);
    if (frame.weather.is_there != 0) color = behindFalling(color, uv);
    if (frame.lens.blur > 0) color = blurred(color, uv);

    // Darker toward the corners, as through a lens.
    float2 from_middle = uv - 0.5;
    float edges = saturate(1 - 0.6 * frame.lens.edges * dot(from_middle, from_middle));
    color = film(color * frame.takes * around.taken_in * frame.lens.exposure * edges);
    color = lerp(brightness(color), color, frame.lens.color);
    color = forScreen(color);

    // One step of noise, so slow gradients do not show bands.
    color += (hash(float3(pixel, frac(frame.time) * 61)) - 0.5) / 255;
    images[finished_written][pixel] = float4(color, 1);
}

/// Of a strong card each thread finishes one pixel, of a weak one four that lie together.
[shader("compute")] [numthreads(8, 8, 1)]
void finish(uint3 id : SV_DispatchThreadID) {
    static const int beside = is_strong ? 1 : 2;

    uint width, height;
    images[finished_written].GetDimensions(width, height);
    int2 first = int2(id.xy) * beside;
    if (first.x >= width || first.y >= height) return;

    int2 size = int2(width, height);
    float3 color[4];
    float3 middle = 0;
    for (int i = 0; i < beside * beside; i++) {
        color[i] = sharpened(min(first + int2(i & 1, i >> 1), size - 1), size);
        middle += color[i] / (beside * beside);
    }

    float2 uv = (first + 0.5 * beside) / size;
    Around around = { glowAt(uv) };
    around.taken_in = takenIn(lerp(middle, around.glow, glow_share), uv);
    for (int i = 0; i < beside * beside; i++) finishPixel(min(first + int2(i & 1, i >> 1), size - 1), size, color[i], around);
}

/// Makes the finished picture as large as the screen, and gives edges back what they lose by that, without going past their surroundings.
[shader("compute")] [numthreads(8, 8, 1)]
void enlarge(uint3 id : SV_DispatchThreadID) {
    static const float strength = 0.3;

    uint2 size;
    images[screen].GetDimensions(size.x, size.y);
    if (any(id.xy >= size)) return;

    uint2 from;
    textures[finished_read].GetDimensions(from.x, from.y);
    SharpReads reads = SharpReads((id.xy + 0.5) / float2(size), float2(from));

    float3 color = 0;
    float3 low = 1;
    float3 high = 0;
    float3 beside = 0;
    float total = 0;
    for (int i = 0; i < 5; i++) {
        float3 one = textures[finished_read].SampleLevel(smooth, reads.at[i].xy, 0).rgb;
        color += one * reads.at[i].z;
        total += reads.at[i].z;
        low = min(low, one);
        high = max(high, one);
        beside += i == 0 ? 0 : one / 4;
    }
    color /= total;
    images[screen][id.xy] = float4(clamp(color + (color - beside) * strength, low, high), 1);
}
