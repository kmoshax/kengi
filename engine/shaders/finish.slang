// From light to the colours of the screen: air, glow, brightness, film colours and panels.
import noise;
import picture;
import spline;

/// Which of the pictures of what shines is made.
static uint glow_level = thing;

float brightness(float3 color) {
    return dot(color, float3(0.2126, 0.7152, 0.0722));
}

/// How much of the large picture is used, in each direction.
float2 usedPart() {
    uint width, height;
    textures[hdr].GetDimensions(width, height);
    return float2(frame.drawn) / float2(width, height);
}

/// Bright areas roll off softly and lose colour, like on film, and no colour turns into another one on the way (AgX, by Troy Sobotka).
float3 film(float3 color) {
    // Each layer of a film also sees a little of what is meant for the others, which makes leaves warmer and leaves grey alone.
    static const float3x3 layers = float3x3(
        0.88, 0.18, -0.06,
        0.03, 0.95, 0.02,
        0.01, 0.03, 0.96);
    static const float3x3 toward_grey = float3x3(
        0.842479, 0.078434, 0.079224,
        0.042328, 0.878469, 0.079166,
        0.042376, 0.078434, 0.879143);
    static const float3x3 away_from_grey = float3x3(
        1.196879, -0.098021, -0.099030,
        -0.052897, 1.151903, -0.098961,
        -0.052972, -0.098043, 1.151074);
    // The darkest and the brightest light that can be told apart, in steps of twice as much.
    static const float darkest = -12.47393;
    static const float brightest = 4.026069;
    /// What is brighter than this gets brighter, and what is darker gets darker.
    static const float middle = 0.45;
    static const float contrast = 1.2;

    float3 seen = max(mul(toward_grey, max(mul(layers, color), 0)), 1e-10);
    float3 step = saturate((log2(seen) - darkest) / (brightest - darkest));
    float3 square = step * step;
    float3 fourth = square * square;
    float3 shown = 15.5 * fourth * square - 40.14 * fourth * step + 31.96 * fourth
        - 6.868 * square * step + 0.4298 * square + 0.1191 * step - 0.00232;

    shown = middle * pow(max(shown, 0) / middle, contrast);
    shown = lerp(brightness(shown), shown, frame.colourfulness);
    return saturate(pow(max(mul(away_from_grey, shown), 0), 2.2));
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

/// A camera opens and closes slowly, and only so far that shade stays darker than sunlight.
[shader("compute")] [numthreads(1, 1, 1)]
void adapt() {
    static const int sample_count = 1024;
    /// How bright an open landscape is by day, and how much light the film then gets.
    static const float usual = 0.4;
    static const float usual_light = 0.8;
    /// Of the difference to that, 1 would take away all.
    static const float share = 0.6;

    float sum = 0;
    for (int i = 0; i < sample_count; i++) {
        // Steps of the golden ratio spread evenly. The middle of the picture matters most.
        float2 uv = float2((i + 0.5) / sample_count, frac(i * 0.61803399)) * 0.8 + 0.1;
        uv *= usedPart();
        float3 color = textures[hdr].SampleLevel(smooth, uv, 0).rgb;
        sum += log2(clamp(brightness(color), 0.002, 8));
    }

    float average = exp2(sum / sample_count);
    float wanted = usual_light * pow(usual / average, share);
    float before = frame.adapted[0];
    float seconds = clamp(frame.time - frame.adapted[1], 0, 0.1);
    float speed = wanted < before ? 2.5 : 1.2;
    frame.adapted[0] = before <= 0 ? wanted : before * pow(wanted / before, 1 - exp(-seconds * speed));
    frame.adapted[1] = frame.time;
}

/// What shines spreads a little, as in an eye or a lens. Each picture is a quarter the size of the one before.
[shader("compute")] [numthreads(8, 8, 1)]
void glow(uint3 id : SV_DispatchThreadID) {
    uint level = glow_level;
    uint width, height;
    images[glow_written + level].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    int from = level == 0 ? hdr : glow_read + level - 1;
    uint from_width, from_height;
    textures[from].GetDimensions(from_width, from_height);
    float2 from_pixel = 1 / float2(from_width, from_height);
    float2 uv = (id.xy + 0.5) * 4 * from_pixel;
    float2 end = 1;
    if (level == 0) {
        uv *= usedPart();
        end = (float2(frame.drawn) - 0.5) * from_pixel;
    }

    float3 sum = 0;
    float total = 0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            float2 offset = float2(x, y) * 1.6;
            float3 color = textures[from].SampleLevel(smooth, min(uv + offset * from_pixel, end), 0).rgb;
            // One very bright dot must not flicker over half the picture.
            float weight = exp(-dot(offset, offset) * 0.16) / (level == 0 ? 1 + dot(color, float3(0.2, 0.7, 0.1)) * 0.25 : 1);
            sum += min(color, 60) * weight;
            total += weight;
        }
    }
    images[glow_written + level][id.xy] = float4(sum / total, 1);
}

/// Drawn smaller than the screen: gives edges back some of their sharpness, without going past their surroundings.
float3 sharpened(float3 color, float2 uv, float2 used, float2 size) {
    float3 low = color;
    float3 high = color;
    float3 sum = 0;
    for (int i = 0; i < 4; i++) {
        float2 offset = float2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0);
        float3 neighbour = textures[hdr].SampleLevel(smooth, clamp(uv * used + offset / size, 0, used - 0.5 / size), 0).rgb;
        low = min(low, neighbour);
        high = max(high, neighbour);
        sum += neighbour;
    }
    return clamp(color + (color - sum / 4) * 0.7, low, high);
}

/// Adds the sunlight that hangs in the air.
float3 withAir(float3 color, float2 uv) {
    if (frame.dust <= 0.02) return color;
    int2 pixel = int2(uv * float2(frame.drawn));
    float sun_in_air = airAt(pixel, distanceAt(pixel)).sun;

    float toward_sun = dot(normalize(wayThrough(uv)), frame.sun_direction);
    float mist = 0.0022 * frame.dust;
    return color + frame.sun_light * sun_in_air * mist * (0.35 + 1.2 * pow(saturate(toward_sun * 0.5 + 0.5), 5));
}

float3 withGlow(float3 color, float2 uv) {
    float3 wide = is_strong ? enlarged(glow_read + 1, uv) : textures[glow_read + 1].SampleLevel(smooth, uv, 0).rgb;
    float3 glowing = textures[glow_read].SampleLevel(smooth, uv, 0).rgb * 0.45 + wide * 0.33 + enlarged(glow_read + 2, uv) * 0.22;
    return lerp(color, glowing, 0.055);
}

/// From an amount of light to the number a screen wants for it (sRGB).
float3 forScreen(float3 color) {
    return select(color <= 0.0031308, color * 12.92, 1.055 * pow(color, 1 / 2.4) - 0.055);
}

/// Aim marks: four short lines around an open middle.
float3 withAimMarks(float3 color, uint2 pixel, uint width, uint height) {
    static const float half_thickness = 1.1;
    static const float begin = 5;
    static const float end = 13;

    float2 from_middle = abs(float2(pixel) + 0.5 - float2(width, height) * 0.5);
    float unit = height / 1080.0;
    bool upright = from_middle.x < half_thickness * unit && from_middle.y > begin * unit && from_middle.y < end * unit;
    bool level = from_middle.y < half_thickness * unit && from_middle.x > begin * unit && from_middle.x < end * unit;
    if (upright || level) color = lerp(color, 1, 0.75);
    return color;
}

/// Flat shapes from the game, such as a list of things to choose from.
float3 withPanels(float3 color, uint2 pixel, uint width, uint height) {
    bool above_all = height * 0.5 - pixel.y > (frame.panel_top + 0.01) * height;
    uint panel_count = above_all ? 0 : frame.panel_count;
    for (uint i = 0; i < panel_count; i++) {
        Panel panel = frame.panels[i];
        float2 position = (float2(pixel.x + 0.5 - width * 0.5, height * 0.5 - pixel.y - 0.5)) / height;
        float2 outside = abs(position - panel.center) - panel.size * 0.5;
        color = lerp(color, panel.color, saturate(-max(outside.x, outside.y) * height + 0.5));
    }
    return color;
}

/// The bits tell it even where the compiler believes that there are only numbers.
bool isNumber(float value) {
    return (asuint(value) & 0x7fffffff) <= 0x7f800000;
}

/// One such point spreads over everything that glows, so it is a fault however small it is.
void countBroken(float3 color, float2 uv) {
    if (isNumber(color.r) && isNumber(color.g) && isNumber(color.b)) return;

    uint before;
    InterlockedAdd(frame.broken.count, 1, before);
    if (before == 0) frame.broken.at = frame.eye + wayThrough(uv) * distanceAt(int2(uv * float2(frame.drawn)));
}

[shader("compute")] [numthreads(8, 8, 1)]
void finish(uint3 id : SV_DispatchThreadID) {
    uint width, height;
    images[screen].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    float2 size = float2(width, height);
    float2 uv = (id.xy + 0.5) / size;
    float2 used = usedPart();
    float3 color = textures[hdr].SampleLevel(smooth, min(uv * used, used - 0.5 / size), 0).rgb;
    if (frame.broken != nullptr) countBroken(color, uv);
    if (frame.drawn.y < height) color = sharpened(color, uv, used, size);
    if (is_strong) color = withAir(color, uv);
    color = withGlow(color, uv);

    // Darker toward the corners, as through a lens.
    float2 from_middle = uv - 0.5;
    color = film(color * frame.adapted[0] * (1 - 0.6 * dot(from_middle, from_middle)));
    color = forScreen(color);
    color = withAimMarks(color, id.xy, width, height);
    color = withPanels(color, id.xy, width, height);

    // One step of noise, so slow gradients do not show bands.
    color += (hash(float3(id.xy, frac(frame.time) * 61)) - 0.5) / 255;
    images[screen][id.xy] = float4(color, 1);
}
