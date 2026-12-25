// Where the pixels of a picture are in the world.
__exported import frame;

/// How far away a pixel is along the view. Beyond the part that was drawn there is nothing near.
float distanceAt(int2 pixel) {
    // Where the view begins, as in renderer/view.zig.
    static const float near = 0.05;
    bool is_drawn = all(pixel >= 0) && all(pixel < int2(frame.drawn));
    return near / max(is_drawn ? textures[depth].Load(int3(pixel, 0)).r : 0, 1e-6);
}

/// The way from the eye through a place in the picture that is drawn now, 1 long along the view.
float3 wayThrough(float2 uv) {
    float2 on_screen = uv * 2 - 1 - frame.offset;
    return frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y;
}

/// Which of the two holds this picture together with all before it, and which one all but this.
static int gathered_now = int(frame.tick & 1);
static int gathered_before = 1 - gathered_now;

float brightness(float3 color) {
    return dot(color, float3(0.2126, 0.7152, 0.0722));
}

/// Pressed together, so that one very bright point does not outshine all others that it is mixed with (Brian Karis, "Tone Mapping", 2013).
float3 mild(float3 light) {
    return light / (1 + max(light.r, max(light.g, light.b)));
}

float3 fromMild(float3 light) {
    return light / max(1 - max(light.r, max(light.g, light.b)), 1e-4);
}

/// What `air` found around a pixel.
struct InAir {
    /// How open the place is to its surroundings.
    float open;
    /// How many metres of the air in front of it the sun shines on.
    float sun;
};

/// From the sixteen half-size pixels around this one, without those that belong to something else.
InAir airAt(int2 pixel, float far) {
    float2 sum = 0;
    float total = 0;
    for (int y = -2; y < 2; y++) {
        for (int x = -2; x < 2; x++) {
            int2 there = clamp((pixel + 1) / 2 + int2(x, y), 0, int2(frame.drawn) / 2 - 1);
            float3 found = textures[air_read].Load(int3(there, 0)).rgb;
            float weight = 1 / (0.02 + abs(found.b - far) / far);
            sum += found.rg * weight;
            total += weight;
        }
    }
    sum /= total;
    return { sum.r, sum.g };
}
