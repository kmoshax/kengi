// From light to the colours of the screen: air, glow, brightness, film colours and panels.
import frame;
import noise;
import shadows;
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

/// How far away a pixel is along the view. Beyond the part that was drawn there is nothing near.
float distanceAt(int2 pixel) {
    // Where the view begins, as in renderer/view.zig.
    static const float near = 0.05;
    bool is_drawn = all(pixel >= 0) && all(pixel < int2(frame.drawn));
    return near / max(is_drawn ? textures[depth].Load(int3(pixel, 0)).r : 0, 1e-6);
}

/// The way from the eye through a place in the picture, 1 long along the view.
float3 wayThrough(float2 uv) {
    float2 on_screen = uv * 2 - 1;
    return frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y;
}

/// Which way the surface looks, from the neighbours that are most likely on the same one.
float3 normalAt(int2 pixel, float2 pixel_size, float3 position, float far) {
    float left = distanceAt(pixel - int2(1, 0));
    float right = distanceAt(pixel + int2(1, 0));
    float up = distanceAt(pixel - int2(0, 1));
    float down = distanceAt(pixel + int2(0, 1));

    float3 across = abs(left - far) < abs(right - far)
        ? position - wayThrough((pixel + float2(-0.5, 0.5)) * pixel_size) * left
        : wayThrough((pixel + float2(1.5, 0.5)) * pixel_size) * right - position;
    float3 downward = abs(up - far) < abs(down - far)
        ? position - wayThrough((pixel + float2(0.5, -0.5)) * pixel_size) * up
        : wayThrough((pixel + float2(0.5, 1.5)) * pixel_size) * down - position;
    float3 normal = normalize(cross(downward, across));
    return dot(normal, position) > 0 ? -normal : normal;
}

/// How open a place is to its surroundings, from 0 to 1, for light that comes from everywhere. Along a few lines through the pixel it
/// finds how high things rise on both sides, and what is left between those two horizons is counted exactly (Jimenez and others,
/// "Practical Real-Time Strategies for Accurate Indirect Occlusion", 2016). `turn` is a different number for each pixel.
float openToSurroundings(int2 pixel, float2 pixel_size, float3 position, float3 normal, float far, float turn) {
    static const float reach = 0.8;
    static const int line_count = 2;
    static const int step_count = 4;
    static const float half_turn = 3.14159265;

    int2 size = int2(frame.drawn);
    float3 to_eye = normalize(-position);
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
                float3 to_there = wayThrough((there + 0.5) * pixel_size) * distanceAt(there) - position;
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
    float3 position = way * far;
    // Sixteen patterns next to each other, which the last pass blurs together.
    float turn = frac(((id.x & 3) * 4 + (id.y & 3) * 7) / 16.0 + 0.03);

    float open = 1;
    if (far < 80) open = openToSurroundings(pixel, pixel_size, position, normalAt(pixel, pixel_size, position, far), far, turn);
    float light = 0;
    if (frame.dust > 0.02) light = sunInAir(way, far, turn);
    images[air_written][id.xy] = float4(open, light, far, 0);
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

/// Darkens corners and adds the light that hangs in the air, as `air` found them.
float3 withAir(float3 color, float2 uv) {
    // The sixteen half-size pixels around this one, without those that belong to something else.
    int2 pixel = int2(uv * float2(frame.drawn));
    float far = distanceAt(pixel);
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
    float open = sum.r;
    float sun_in_air = sum.g;

    // Corners get little light from around, but sunlight reaches them all the same.
    float bright = saturate(brightness(color) * frame.adapted[0] * 0.7);
    color *= lerp(open, 1, lerp(frame.corner_light.x, frame.corner_light.y, bright));

    float3 direction = normalize(wayThrough(uv));
    float toward_sun = dot(direction, frame.sun_direction);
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

[shader("compute")] [numthreads(8, 8, 1)]
void finish(uint3 id : SV_DispatchThreadID) {
    uint width, height;
    images[screen].GetDimensions(width, height);
    if (id.x >= width || id.y >= height) return;

    float2 size = float2(width, height);
    float2 uv = (id.xy + 0.5) / size;
    float2 used = usedPart();
    float3 color = textures[hdr].SampleLevel(smooth, min(uv * used, used - 0.5 / size), 0).rgb;
    if (frame.drawn.y < height) color = sharpened(color, uv, used, size);
    if (is_strong) color = withAir(color, uv);
    color = withGlow(color, uv);

    // Darker toward the corners, as through a lens.
    float2 from_middle = uv - 0.5;
    color = film(color * frame.adapted[0] * (1 - 0.6 * dot(from_middle, from_middle)));
    color = forScreen(color);
    color = withPanels(color, id.xy, width, height);

    // One step of noise, so slow gradients do not show bands.
    color += (hash(float3(id.xy, frac(frame.time) * 61)) - 0.5) / 255;
    images[screen][id.xy] = float4(color, 1);
}
