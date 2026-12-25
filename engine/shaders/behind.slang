// Everything solid in the picture, for clear things that are drawn after it by a piece with `looks_behind`.
__exported import frame;

struct Behind {
    /// With all light and haze.
    float3 color;
    /// Far beyond everything where there is only sky.
    float3 position;
};

/// Metres from the eye to where a picture begins.
static float near = mul(frame.view, float4(0, 0, 0, 1)).z;

/// `pixel` is a place in the picture, counted in pixels.
Behind behindPixel(float2 pixel) {
    float2 size;
    textures[behind].GetDimensions(size.x, size.y);
    float2 last = float2(frame.drawn) - 0.5;
    pixel = clamp(pixel, 0.5, last);

    float2 on_screen = pixel / float2(frame.drawn) * 2 - 1;
    float3 way = frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y;
    float depth = textures[behind_depth].Load(int3(int2(pixel), 0)).r;
    return { textures[behind].SampleLevel(smooth, pixel / size, 0).rgb, frame.eye + way * near / max(depth, 1e-6) };
}

/// Where a point of the world is in the picture, counted in pixels.
float2 pixelOf(float3 position) {
    float4 place = mul(frame.view, float4(position, 1));
    return (place.xy / place.w * 0.5 + 0.5) * float2(frame.drawn);
}

enum Met {
    something,
    /// Only the sky.
    nothing,
    /// The way leaves the picture, or goes on behind something.
    unknown,
}

/// What a ray meets in the picture, with all light and with the air between it and the eye.
struct Seen {
    Met met;
    float3 color;
}

/// How deep the picture is there. Like all depths it falls toward 0 far away, along straight lines.
float depthAt(float2 pixel) {
    return textures[behind_depth].Load(int3(int2(pixel), 0)).r;
}

/// Follows a ray through the picture (McGuire and Mara, "Efficient GPU Screen-Space Ray Tracing", 2014). It sees whatever is drawn, also
/// what `traceWorld` knows nothing of. `start` between 0 and 1 is how much of the first step is left out.
Seen seenInPicture(float3 from, float3 way, float start) {
    static const int steps = 32;
    static const int halvings = 5;
    static const Seen unknown = { Met.unknown, float3(0) };

    float4 begins = mul(frame.view, float4(from, 1));
    float4 ends = mul(frame.view, float4(way, 0));
    if (ends.w <= 1e-3) return unknown;

    float2 half_size = float2(frame.drawn) * 0.5;
    float3 first = float3((begins.xy / begins.w + 1) * half_size, begins.z / begins.w);
    float3 along = float3((ends.xy / ends.w + 1) * half_size, 0) - first;

    float2 room = select(along.xy > 0, float2(frame.drawn) - 1 - first.xy, first.xy - 1);
    float2 until_edge = room / max(abs(along.xy), 1e-3);
    float share = saturate(min(until_edge.x, until_edge.y));
    float3 step = along * share / steps;

    for (int i = 0; i < steps; i++) {
        float3 here = first + step * (i + 1 - start);
        if (depthAt(here.xy) <= here.z) continue;

        float3 back = step * 0.5;
        for (int halving = 0; halving < halvings; halving++) {
            here += depthAt(here.xy) > here.z ? -back : back;
            back *= 0.5;
        }
        Behind found = behindPixel(here.xy);
        float found_far = near / max(depthAt(here.xy), 1e-6);
        float ray_far = near / max(here.z, 1e-6);
        static const float thickness = 0.04;
        bool is_there = abs(ray_far - found_far) < 0.3 + found_far * thickness;
        return is_there ? Seen(Met.something, found.color) : unknown;
    }
    return share < 1 ? unknown : Seen(Met.nothing, float3(0));
}
