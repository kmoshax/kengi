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

static const int sample_count = 1024;

/// Places spread evenly over the picture, by steps of the golden ratio. The middle matters most.
float2 samplePlace(int number) {
    return float2((number + 0.5) / sample_count, frac(number * 0.61803399)) * 0.8 + 0.1;
}

/// Tells how much of the picture is only white or only black.
void judge() {
    float burnt = 0;
    float black = 0;
    for (int i = 0; i < sample_count; i++) {
        float shown = brightness(film(lightThrough(samplePlace(i)) * frame.adapted[0]));
        burnt += shown > 0.9 ? 1 : 0;
        black += shown < 0.001 ? 1 : 0;
    }
    frame.broken.burnt = burnt / sample_count;
    frame.broken.black = black / sample_count;
}

/// An eye opens and closes slowly, and only so far that shade stays darker than sunlight. Whoever suddenly looks at something else has
/// eyes that are used to it already.
[shader("compute")] [numthreads(1, 1, 1)]
void adapt() {
    /// How bright an open landscape is by day, and how much light the film then gets.
    static const float usual = 0.4;
    static const float usual_light = 0.8;
    /// Of the difference to that, 1 would take away all.
    static const float share = 0.6;

    float sum = 0;
    for (int i = 0; i < sample_count; i++) {
        float3 color = lightThrough(samplePlace(i));
        sum += log2(clamp(brightness(color), 0.002, 8));
    }

    float average = exp2(sum / sample_count);
    float wanted = usual_light * pow(usual / average, share);
    float before = frame.adapted[0];
    float seconds = clamp(frame.time - frame.adapted[1], 0, 0.1);
    float speed = wanted < before ? 5 : 1.2;
    bool is_used_to_it = before <= 0 || frame.before.is_known == 0;
    frame.adapted[0] = is_used_to_it ? wanted : before * pow(wanted / before, 1 - exp(-seconds * speed));
    frame.adapted[1] = frame.time;
    if (frame.broken != nullptr) judge();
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
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            float2 offset = float2(x, y) * 1.6;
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

float3 withGlow(float3 color, float2 uv) {
    float3 wide = is_strong ? enlarged(glow_read + 1, uv) : textures[glow_read + 1].SampleLevel(smooth, uv, 0).rgb;
    float3 glowing = textures[glow_read].SampleLevel(smooth, uv, 0).rgb * 0.45 + wide * 0.33 + enlarged(glow_read + 2, uv) * 0.22;
    return lerp(color, glowing, 0.055);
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

[shader("compute")] [numthreads(8, 8, 1)]
void finish(uint3 id : SV_DispatchThreadID) {
    uint width, height;
    images[screen].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    float2 size = float2(width, height);
    float2 uv = (id.xy + 0.5) / size;
    float3 color = withGlow(sharpened(int2(id.xy), int2(size)), uv);
    if (frame.lens.blur > 0) color = blurred(color, uv);

    // Darker toward the corners, as through a lens.
    float2 from_middle = uv - 0.5;
    color = film(color * frame.adapted[0] * frame.lens.exposure * saturate(1 - 0.6 * frame.lens.edges * dot(from_middle, from_middle)));
    color = lerp(brightness(color), color, frame.lens.color);
    color = forScreen(color);

    // One step of noise, so slow gradients do not show bands.
    color += (hash(float3(id.xy, frac(frame.time) * 61)) - 0.5) / 255;
    images[screen][id.xy] = float4(color, 1);
}
