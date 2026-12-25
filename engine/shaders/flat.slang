// Flat things over the finished picture: boxes, arcs, letters, outlines and pictures. All of them are one draw call: a rectangle for each, in the
// order in which the game said them, and the pixel asks what it is.
import frame;
import noise;

struct FlatPoint {
    float4 place : SV_Position;
    /// Where it is in the picture, which is 1 high and has 0 in its middle.
    float2 page : PAGE;
    /// Where it is in the thing, as that is turned. For an outline in steps.
    float2 inside : INSIDE;
    nointerpolation uint which : WHICH;
};

Outlines outlinesOf(Flat thing) {
    return thing.shape == letter ? frame.letters : frame.drawn_shapes;
}

[shader("vertex")]
FlatPoint flatVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    static const float2 corners[6] = {
        float2(-1, -1), float2(1, -1), float2(1, 1),
        float2(-1, -1), float2(1, 1), float2(-1, 1),
    };
    Flat thing = frame.flats[which];
    float2 corner = corners[vertex];
    // Half a pixel in every direction, so that none is left out that the thing touches.
    float around = (thing.soft + 1.5 / frame.picture.y) * 0.5;

    float2 inside;
    float2 away;
    if (thing.shape == box || thing.shape == picture) {
        away = corner * (thing.half + around);
        inside = away;
    } else if (thing.shape == arc) {
        away = corner * (thing.half.x + thing.half.y + around);
        inside = away;
    } else {
        Outline outline = outlinesOf(thing).shapes[thing.number];
        inside = select(corner > 0, outline.high, outline.low) + corner * around / thing.half.x;
        away = inside * thing.half.x;
    }

    FlatPoint output;
    output.page = thing.at + thing.along * away.x + float2(-thing.along.y, thing.along.x) * away.y;
    output.place = float4(output.page * float2(frame.picture.y / frame.picture.x, -1) * 2, 0, 1);
    output.inside = inside;
    output.which = which;
    return output;
}

/// How much of a pixel is covered whose middle is so far outside of the edge.
float covered(float outside, float soft) {
    float pixel = 1 / frame.picture.y;
    float seen = saturate(0.5 - outside / max(soft, pixel));
    return soft > pixel ? smoothstep(0, 1, seen) : seen;
}

/// A line thinner than a pixel is drawn as wide as one, and as much fainter.
float inBox(Flat thing, float2 at) {
    float least = 0.5 / frame.picture.y;
    float2 half = max(thing.half, least);
    float2 past = abs(at) - half + thing.corner;
    float outside = min(max(past.x, past.y), 0) + length(max(past, 0)) - thing.corner;
    if (thing.border > 0) {
        float line = max(thing.border * 0.5, least);
        outside = abs(outside + line) - line;
    }
    return covered(outside, thing.soft) * (thing.half.x / half.x) * (thing.half.y / half.y);
}

float inArc(Flat thing, float2 at) {
    float half = max(thing.half.y, 0.5 / frame.picture.y);
    float seen = covered(abs(length(at) - thing.half.x) - half, thing.soft) * thing.half.y / half;
    static const float whole = 3.1415;
    if (thing.open >= whole) return seen;
    // Its ends are cut straight toward the middle.
    float past_end = abs(at.y) * cos(thing.open) - at.x * sin(thing.open);
    return seen * covered(past_end, thing.soft);
}

float2 placeOf(uint packed) {
    return float2(int2(packed << 16, packed) >> 16);
}

/// How often the outline goes around a pixel, seen from it to the right, or upward when `is_turned`. Each curve that is crossed there counts
/// up or down, and one that is crossed within the pixel only in part. The second number is how near the nearest of those is.
///
/// Which of the two places counts, where a curve comes to the height of the pixel, is read from a table by the sides on which its three
/// points are. So there are never sparks where curves meet, whatever is lost in rounding (Lengyel 2017, and as he does it since 2026).
float2 timesAround(Outlines outlines, Band band, float2 at, float pixel, bool is_turned) {
    float times = 0;
    float near = 0;
    for (uint i = 0; i < band.count; i++) {
        Curve curve = outlines.curves[band.first + i];
        float2 begin = placeOf(curve.begin);
        float2 via = placeOf(curve.via);
        float2 end = placeOf(curve.end);
        if (is_turned) {
            begin = begin.yx;
            via = via.yx;
            end = end.yx;
        }
        // Those that reach farthest come first, so all others end before the pixel too.
        if (max(max(begin.x, via.x), end.x) < at.x - pixel * 0.5) break;

        uint sides = (begin.y < at.y ? 1 : 0) | (via.y < at.y ? 2 : 0) | (end.y < at.y ? 4 : 0);
        uint counts = 0x2e74 >> sides;
        if ((counts & 0x101) == 0) continue;

        float2 bend = begin - via * 2 + end;
        float2 way = begin - via;
        float2 from = begin - at;
        float root = sqrt(max(way.y * way.y - bend.y * from.y, 0));
        float2 when = bend.y == 0 ? float2(from.y * 0.5 / way.y) : float2(way.y - root, way.y + root) / bend.y;
        float2 far = ((bend.x * when - way.x * 2) * when + from.x) / pixel;

        if ((counts & 1) != 0) {
            times += saturate(far.x + 0.5);
            near = max(near, saturate(1 - abs(far.x) * 2));
        }
        if ((counts & 0x100) != 0) {
            times -= saturate(far.y + 0.5);
            near = max(near, saturate(1 - abs(far.y) * 2));
        }
    }
    return float2(is_turned ? -times : times, near);
}

/// `pixel` is how many steps one is wide and high. For a soft edge it is a larger one.
float inOutline(Flat thing, float2 at, float2 pixel) {
    Outlines outlines = outlinesOf(thing);
    Outline outline = outlines.shapes[thing.number];
    if (outline.rows == 0) return 0;

    pixel = max(pixel, thing.soft / thing.half.x);
    float2 part = (at - outline.low) / max(outline.high - outline.low, 1);
    uint row = uint(clamp(part.y * outline.rows, 0, outline.rows - 1));
    uint column = uint(clamp(part.x * outline.columns, 0, outline.columns - 1));

    float2 level = timesAround(outlines, outlines.bands[outline.first + row], at, pixel.x, false);
    float2 upright = timesAround(outlines, outlines.bands[outline.first + outline.rows + column], at.yx, pixel.y, true);
    float both = abs(level.x * level.y + upright.x * upright.y) / max(level.y + upright.y, 1e-5);
    return saturate(max(both, min(abs(level.x), abs(upright.x))));
}

/// The colours of a picture are multiplied by how much is there already, so its edges mix rightly. A soft one is read from a smaller copy.
float4 inPicture(Flat thing, float2 at) {
    float2 uv = at / thing.half * float2(0.5, -0.5) + 0.5;
    Texture2D<float4> shown = pictures[NonUniformResourceIndex(thing.number)];
    uint width, height;
    shown.GetDimensions(width, height);
    float level = shown.CalculateLevelOfDetail(smooth, uv);
    float softest = log2(max(thing.soft / thing.half.y * 0.5 * height, 1));
    float4 color = shown.SampleLevel(smooth, uv, max(level, softest));

    float2 outside = abs(at) - thing.half;
    return color * covered(max(outside.x, outside.y), 0);
}

/// Its colour at a height from 0 to 1, as an amount of light.
float4 colorOf(Flat thing, float height) {
    float4 low = float4(uint4(thing.low_color, thing.low_color >> 8, thing.low_color >> 16, thing.low_color >> 24) & 255) / 255;
    float4 high = float4(uint4(thing.high_color, thing.high_color >> 8, thing.high_color >> 16, thing.high_color >> 24) & 255) / 255;
    float4 color = lerp(low, high, saturate(height));
    float3 light = select(color.rgb <= 0.04045, color.rgb / 12.92, pow((color.rgb + 0.055) / 1.055, 2.4));
    return float4(light, color.a);
}

[shader("fragment")]
float4 flatPixel(FlatPoint input) : SV_Target {
    Flat thing = frame.flats[input.which];
    float2 pixel = fwidth(input.inside);

    float seen;
    float height;
    // What is not a plain colour is multiplied by the one that the thing has.
    float4 own = 1;
    if (thing.shape == picture) {
        own = inPicture(thing, input.inside);
        seen = 1;
        height = input.inside.y / thing.half.y * 0.5 + 0.5;
    } else if (thing.shape == box) {
        seen = inBox(thing, input.inside);
        height = input.inside.y / thing.half.y * 0.5 + 0.5;
    } else if (thing.shape == arc) {
        seen = inArc(thing, input.inside);
        height = input.inside.y / (thing.half.x + thing.half.y) * 0.5 + 0.5;
    } else {
        seen = inOutline(thing, input.inside, pixel);
        Outline outline = outlinesOf(thing).shapes[thing.number];
        height = (input.inside.y - outline.low.y) / max(outline.high.y - outline.low.y, 1);
    }

    float2 outside = abs(input.page - thing.window.xy) - thing.window.zw;
    seen *= covered(outside.x, thing.window_soft.x) * covered(outside.y, thing.window_soft.y);

    float4 color = colorOf(thing, height);
    seen *= color.a;
    // One step of noise, so that what fades slowly does not show bands.
    if (seen < 1) seen = saturate(seen + (hash(float3(input.place.xy, 7)) - 0.5) / 255 * step(1.0 / 255, seen));
    return float4(color.rgb * seen, seen) * own;
}
