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

/// What this picture knows about a pixel of the screen, from the nine of its own around that place. Colours are shades.
struct Now {
    float3 color;
    /// How much that is worth: 1 when a pixel lies right there.
    float share;
    float3 mean;
    /// How much the nine differ.
    float3 spread;
    /// The one of them that is closest to the eye. An edge moves with what is in front.
    int2 nearest;
};

/// `at` is a place among the pixels of this picture.
Now lookAround(float2 at, float larger) {
    // A Gaussian that is nearly 0 more than one pixel away.
    static const float falls = 3;
    static const float usual = 3.14159 / falls;

    int2 middle = int2(at);
    Now now = {};
    float3 squares = 0;
    float total = 0;
    float nearest = -1;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            int2 pixel = clamp(middle + int2(x, y), 0, int2(frame.drawn) - 1);
            float3 light = textures[hdr].Load(int3(pixel, 0)).rgb;
            if (frame.broken != nullptr && x == 0 && y == 0) countBroken(light, pixel);
            float3 color = toShades(mild(light));

            float2 away = (middle + int2(x, y) + 0.5 - at) * larger;
            float weight = exp(-falls * dot(away, away));
            now.color += color * weight;
            total += weight;
            now.mean += color / 9;
            squares += color * color / 9;

            float nearness = textures[depth].Load(int3(pixel, 0)).r;
            if (nearness > nearest) {
                nearest = nearness;
                now.nearest = pixel;
            }
        }
    }
    now.color /= max(total, 1e-6);
    now.share = saturate(total / usual);
    now.spread = sqrt(max(squares - now.mean * now.mean, 0));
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
float calmness(Now now, Known known) {
    float change = abs(now.mean.x - known.mean.x) / max(max(now.mean.x, known.mean.x), 1e-4);
    return 1 - smoothstep(0.1, 0.3, change);
}

/// Something old that lies far outside of what is there now was hidden by something else, or lit differently (Marco Salvi, "An Excursion in
/// Temporal Supersampling", 2016). Gives how many times too far away it was.
float bringNear(inout float3 color, Now now) {
    static const float allowed = 1.1;
    float3 away = abs(color - now.mean) / (now.spread * allowed + 1e-4);
    float too_far = max(max(away.x, away.y), max(away.z, 1));
    color = now.mean + (color - now.mean) / too_far;
    return too_far;
}

[shader("compute")] [numthreads(8, 8, 1)]
void gather(uint3 id : SV_DispatchThreadID) {
    /// So many pictures count: while nothing moves, while only the eye does, and for what moves by itself, such as blades in the wind. Each
    /// of those goes its own way, so the old ones soon show something else.
    static const float most_still = 24;
    static const float most_seen_moving = 10;
    static const float most_moving = 3;

    uint width, height;
    images[gathered_written].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    float2 size = float2(width, height);
    float2 drawn = float2(frame.drawn);
    float2 uv = (id.xy + 0.5) / size;
    Now now = lookAround((uv + frame.offset * 0.5) * drawn, size.y / drawn.y);

    float2 nearest = (now.nearest + 0.5) / drawn;
    float2 moved = textures[moved_read].Load(int3(now.nearest, 0)).rg;
    float2 way = shownBefore(frame.eye + wayThrough(nearest) * distanceAt(now.nearest)) + moved - (nearest - frame.offset * 0.5);
    float2 before = uv + way;
    bool moves = any(moved != 0);

    float3 color = now.color;
    float count = 0;
    bool is_known = frame.before.is_known != 0 && all(before > 0) && all(before < 1);
    if (is_known) {
        // Below 0 where something moved by itself.
        float gathered = textures[gathered_read + gathered_before].Load(int3(int2(before * size), 0)).a;
        bool is_still = !moves && gathered > 0 && length(way * size) < 0.05;

        Known known = remembered(before, size);
        float3 near = known.color;
        float too_far = bringNear(near, now);
        float calm = is_still ? calmness(now, known) : 0;
        float most = is_still ? most_still : moves || gathered < 0 ? most_moving : most_seen_moving;
        count = min(abs(gathered), most) / lerp(too_far, 1, calm);
        color = lerp(lerp(near, known.color, calm), now.color, now.share / (count + now.share));
    }

    count += max(now.share, 1e-3);
    images[gathered_written + gathered_now][id.xy] = float4(max(fromShades(color), 0), moves ? -count : count);
}
