// Lights everything solid, once for each pixel, from what the pieces told about it.
import air;
import lit;
import murk;
import picture;
import shadows;

/// Whether a piece reads what is behind it, so that a copy is needed. It is pushed to `lightSolid`.
static bool looks_behind = thing != 0;

/// How open a place is to its surroundings, from 0 to 1. `turn` is a different number for each pixel.
float openToSurroundings(int2 pixel, float2 pixel_size, float3 position, float far, float turn) {
    static const float reach = 0.8;
    static const int sample_count = 12;

    int2 size = int2(frame.drawn);
    float left = distanceAt(pixel - int2(1, 0));
    float right = distanceAt(pixel + int2(1, 0));
    float up = distanceAt(pixel - int2(0, 1));
    float down = distanceAt(pixel + int2(0, 1));

    // The normal, from the neighbours that are most likely on the same surface.
    float3 across = abs(left - far) < abs(right - far)
        ? position - wayThrough((pixel + float2(-0.5, 0.5)) * pixel_size) * left
        : wayThrough((pixel + float2(1.5, 0.5)) * pixel_size) * right - position;
    float3 downward = abs(up - far) < abs(down - far)
        ? position - wayThrough((pixel + float2(0.5, -0.5)) * pixel_size) * up
        : wayThrough((pixel + float2(0.5, 1.5)) * pixel_size) * down - position;
    float3 normal = normalize(cross(downward, across));
    if (dot(normal, position) > 0) normal = -normal;

    float radius = min(reach / (far * frame.tan_y) * 0.5 * size.y, 160);
    float sum = 0;
    for (int i = 0; i < sample_count; i++) {
        float angle = 6.283 * turn + i * 2.39996;
        float from_middle = radius * sqrt((i + turn) / sample_count);
        int2 there = clamp(pixel + int2(float2(cos(angle), sin(angle)) * from_middle), 0, size - 1);
        float3 to_there = wayThrough((there + 0.5) * pixel_size) * distanceAt(there) - position;
        float squared = dot(to_there, to_there);
        sum += max(0, dot(to_there, normal) - 0.004 * far - 0.015) / (squared + 0.02) * saturate(1 - squared / (reach * reach));
    }
    return lerp(saturate(1 - sum * 0.20), 1, saturate(far / 40 - 1));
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
    float3 position = way * far;
    // Sixteen patterns next to each other, which are blurred together later.
    float turn = frac(((id.x & 3) * 4 + (id.y & 3) * 7) / 16.0 + 0.03);

    float open = 1;
    if (far < 80) open = openToSurroundings(pixel, pixel_size, position, far, turn);
    float light = 0;
    if (frame.dust > 0.02) light = sunInAir(way, far, turn);
    images[air_written][id.xy] = float4(open, light, far, 0);
}

/// Where nothing is.
float3 skyAlong(float3 direction) {
    static const float endless = 1000;
    return isInMurk(direction) ? murky(0, direction, endless) : heaven(direction);
}

float3 colorAt(int2 pixel) {
    float3 way = wayThrough((pixel + 0.5) / float2(frame.drawn));
    float3 direction = normalize(way);
    if (textures[depth].Load(int3(pixel, 0)).r == 0) return skyAlong(direction);

    float along = distanceAt(pixel);
    float far = along * length(way);
    Seen seen = seenAt(pixel);
    if (seen.nature == shining) return hazy(textures[hdr].Load(int3(pixel, 0)).rgb, direction, far);

    // Corners get little light from around, but sunlight and lamps reach them all the same.
    if (is_strong) seen.open *= airAt(pixel, along).open;
    return hazy(lightFrom(seen, frame.eye + way * along, -direction), direction, far);
}

[shader("compute")] [numthreads(8, 8, 1)]
void lightSolid(uint3 id : SV_DispatchThreadID) {
    int2 pixel = int2(id.xy);
    if (any(id.xy >= frame.drawn)) return;

    float4 color = float4(colorAt(pixel), 1);
    images[hdr_written][pixel] = color;
    if (looks_behind) images[behind_written][pixel] = color;
}
