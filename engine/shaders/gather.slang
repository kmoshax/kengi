// Puts each picture together with all before it. Each one looks a part of a pixel beside the last, so together they know what is between the
// pixels: edges get calm, and thin things whole (Brian Karis, "High Quality Temporal Supersampling", 2014).
import moving;
import picture;

/// Brightness, and two differences between colours. What is alike in a picture lies close together in these.
float3 toShades(float3 color) {
    return float3(dot(color, float3(0.25, 0.5, 0.25)), (color.r - color.b) * 0.5, dot(color, float3(-0.25, 0.5, -0.25)));
}

float3 fromShades(float3 shades) {
    float rest = shades.x - shades.z;
    return float3(rest + shades.y, shades.x + shades.z, rest - shades.y);
}

/// The bits tell it even where the compiler believes that there are only numbers.
bool isNumber(float value) {
    return (asuint(value) & 0x7fffffff) <= 0x7f800000;
}

/// One such point stays in everything that is gathered, so it is a fault however small it is.
void countBroken(float3 color, int2 pixel) {
    if (isNumber(color.r) && isNumber(color.g) && isNumber(color.b)) return;

    uint before;
    InterlockedAdd(frame.broken.count, 1, before);
    if (before == 0) frame.broken.at = frame.eye + wayThrough((pixel + 0.5) / float2(frame.drawn)) * distanceAt(pixel);
}

static const int around_count = is_strong ? 9 : 5;
/// The corners come last, because they matter least.
static const int2 places_around[9] = {
    int2(0, 0), int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1), int2(1, 1), int2(-1, 1), int2(1, -1), int2(-1, -1),
};

/// Some pixels of this picture that lie together. Colours are shades.
struct Around {
    int2 middle;
    float3 colors[9];
    float3 mean;
    /// How much they differ.
    float3 spread;
    /// The one of them that is closest to the eye. An edge moves with what is in front.
    int2 nearest;

    __init(int2 middle) {
        this.middle = middle;
        mean = 0;
        nearest = middle;
        float3 squares = 0;
        float highest = -1;
        for (int i = 0; i < around_count; i++) {
            int2 pixel = clamp(middle + places_around[i], 0, int2(frame.drawn) - 1);
            float3 light = textures[hdr].Load(int3(pixel, 0)).rgb;
            if (frame.broken != nullptr && i == 0) countBroken(light, pixel);
            colors[i] = toShades(mild(light));
            mean += colors[i] / around_count;
            squares += colors[i] * colors[i] / around_count;

            float nearness = textures[depth].Load(int3(pixel, 0)).r;
            if (nearness > highest) {
                highest = nearness;
                nearest = pixel;
            }
        }
        spread = sqrt(max(squares - mean * mean, 0));
    }

    /// How far what is there has moved over the screen since the last picture. `moves` is whether it did so by itself.
    float2 wayBefore(out bool moves) {
        float2 uv = (nearest + 0.5) / float2(frame.drawn);
        float2 moved = textures[moved_read].Load(int3(nearest, 0)).rg;
        moves = any(moved != 0);
        return shownBefore(frame.eye + wayThrough(uv) * distanceAt(nearest)) + moved - (uv - frame.offset * 0.5);
    }
};

/// What this picture knows about a pixel of the screen.
struct Now {
    float3 color;
    /// How much that is worth: 1 when a pixel lies right there.
    float share;
};

/// `at` is a place among the pixels of this picture.
Now colorAmong(Around around, float2 at, float larger) {
    // A Gaussian that is nearly 0 more than one pixel away.
    static const float falls = 3;
    static const float usual = 3.14159 / falls;

    Now now = {};
    float total = 0;
    for (int i = 0; i < around_count; i++) {
        float2 away = (around.middle + places_around[i] + 0.5 - at) * larger;
        float weight = exp(-falls * dot(away, away));
        now.color += around.colors[i] * weight;
        total += weight;
    }
    now.color /= max(total, 1e-6);
    now.share = saturate(total / usual);
    return now;
}

/// All pictures before this one at a place between their pixels.
struct Known {
    float3 color;
    /// The mean of what is around it.
    float3 mean;
};

/// Four pixels in each direction, with more weight on those in the middle, which keeps edges sharp (Edwin Catmull and Raphael Rom, 1974).
/// The corners matter little, so five reads are enough (Jorge Jimenez, "Filmic SMAA", 2016).
Known remembered(float2 uv, float2 size) {
    float2 place = uv * size;
    float2 middle = floor(place - 0.5) + 0.5;
    float2 inside = place - middle;
    float2 first = inside * (-0.5 + inside * (1 - 0.5 * inside));
    float2 second = 1 + inside * inside * (-2.5 + 1.5 * inside);
    float2 third = inside * (0.5 + inside * (2 - 1.5 * inside));
    float2 last = inside * inside * (-0.5 + 0.5 * inside);
    float2 both = second + third;

    float2 low = (middle - 1) / size;
    float2 center = (middle + third / both) / size;
    float2 high = (middle + 2) / size;
    float3 reads[5] = {
        float3(center.x, center.y, both.x * both.y),
        float3(center.x, low.y, both.x * first.y),
        float3(low.x, center.y, first.x * both.y),
        float3(high.x, center.y, last.x * both.y),
        float3(center.x, high.y, both.x * last.y),
    };

    Known known = {};
    float total = 0;
    for (int i = 0; i < 5; i++) {
        float3 color = toShades(textures[gathered_read + gathered_before].SampleLevel(smooth, reads[i].xy, 0).rgb);
        known.color += color * reads[i].z;
        known.mean += color / 5;
        total += reads[i].z;
    }
    known.color /= total;
    return known;
}

/// 1 where nothing changed but the small things that come and go between the pixels, and 0 where the light is another one now.
float calmness(Around now, Known known) {
    float change = abs(now.mean.x - known.mean.x) / max(max(now.mean.x, known.mean.x), 1e-4);
    return 1 - smoothstep(0.1, 0.3, change);
}

/// Something old that lies far outside of what is there now was hidden by something else, or lit differently (Marco Salvi, "An Excursion in
/// Temporal Supersampling", 2016). Gives how many times too far away it was.
float bringNear(inout float3 color, Around now) {
    static const float allowed = 1.1;
    float3 away = abs(color - now.mean) / (now.spread * allowed + 1e-4);
    float too_far = max(max(away.x, away.y), max(away.z, 1));
    color = now.mean + (color - now.mean) / too_far;
    return too_far;
}

/// `way` is where the pixel was in the last picture, seen from where it is now.
void gatherPixel(int2 pixel, float2 size, Around around, float2 way, bool moves) {
    /// So many pictures count: while nothing moves, while only the eye does, and for what moves by itself, such as blades in the wind. Each
    /// of those goes its own way, so the old ones soon show something else.
    static const float most_still = 24;
    static const float most_seen_moving = 10;
    static const float most_moving = 3;

    float2 uv = (pixel + 0.5) / size;
    float2 drawn = float2(frame.drawn);
    Now now = colorAmong(around, (uv + frame.offset * 0.5) * drawn, size.y / drawn.y);
    float2 before = uv + way;

    float3 color = now.color;
    float count = 0;
    bool is_known = frame.before.is_known != 0 && all(before > 0) && all(before < 1);
    if (is_known) {
        // Below 0 where something moved by itself.
        float gathered = textures[gathered_read + gathered_before].Load(int3(int2(before * size), 0)).a;
        bool is_still = !moves && gathered > 0 && length(way * size) < 0.05;

        Known known = remembered(before, size);
        float3 near = known.color;
        float too_far = bringNear(near, around);
        float calm = is_still ? calmness(around, known) : 0;
        float most = is_still ? most_still : moves || gathered < 0 ? most_moving : most_seen_moving;
        count = min(abs(gathered), most) / lerp(too_far, 1, calm);
        color = lerp(lerp(near, known.color, calm), now.color, now.share / (count + now.share));
    }

    count += max(now.share, 1e-3);
    images[gathered_written + gathered_now][pixel] = float4(max(fromShades(color), 0), moves ? -count : count);
}

/// Of a strong card each thread gathers one pixel. Where a weak one draws only half as large, four pixels of the screen lie around the
/// same drawn one, so they look around together.
[shader("compute")] [numthreads(8, 8, 1)]
void gather(uint3 id : SV_DispatchThreadID) {
    static const int beside = is_strong ? 1 : 2;
    static const float small_enough = 0.6;

    uint width, height;
    images[gathered_written].GetDimensions(width, height);
    int2 first = int2(id.xy) * beside;
    if (first.x >= width || first.y >= height) return;

    float2 size = float2(width, height);
    float2 drawn = float2(frame.drawn);
    bool together = drawn.y < size.y * small_enough;
    float2 half_offset = frame.offset * 0.5;

    Around around = Around(int2(((first + (together ? 0.5 * beside : 0.5)) / size + half_offset) * drawn));
    bool moves;
    float2 way = around.wayBefore(moves);
    [loop] for (int i = 0; i < beside * beside; i++) {
        int2 pixel = min(first + int2(i & 1, i >> 1), int2(size) - 1);
        if (i > 0 && !together) {
            around = Around(int2(((pixel + 0.5) / size + half_offset) * drawn));
            way = around.wayBefore(moves);
        }
        gatherPixel(pixel, size, around, way, moves);
    }
}
