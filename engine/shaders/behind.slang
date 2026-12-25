// Everything solid in the picture, for clear things that are drawn after it by a piece with `looks_behind`.
__exported import frame;

struct Behind {
    /// With all light and haze.
    float3 color;
    /// Far beyond everything where there is only sky.
    float3 position;
};

/// `pixel` is a place in the picture, counted in pixels.
Behind behindPixel(float2 pixel) {
    // Where a picture begins, as in renderer/view.zig.
    static const float near = 0.05;
    float2 size;
    textures[behind].GetDimensions(size.x, size.y);
    float2 last = float2(frame.drawn) - 0.5;
    pixel = clamp(pixel, 0.5, last);

    float2 on_screen = pixel / float2(frame.drawn) * 2 - 1 - frame.offset;
    float3 way = frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y;
    float nearness = textures[depth].Load(int3(int2(pixel), 0)).r;
    return { textures[behind].SampleLevel(smooth, pixel / size, 0).rgb, frame.eye + way * near / max(nearness, 1e-6) };
}

/// Where a point of the world is in the picture, counted in pixels.
float2 pixelOf(float3 position) {
    float4 place = mul(frame.view, float4(position, 1));
    return (place.xy / place.w * 0.5 + 0.5) * float2(frame.drawn);
}
