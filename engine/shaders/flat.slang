// Flat things over the finished picture: boxes, arcs, letters, outlines and pictures. All of them are one draw call: a rectangle for each, in the
// order in which the game said them, and the pixel asks what it is.
import film;
import light;
import noise;
import shadows;

struct FlatPoint {
    float4 place : SV_Position;
    /// Where it is in the picture, which is 1 high and has 0 in its middle.
    float2 page : PAGE;
    /// Where it is in the thing, as that is turned. For an outline in steps.
    float2 inside : INSIDE;
    nointerpolation uint which : WHICH;
    /// What reaches the eye from right, left, above, below, behind and ahead, for things with a relief. The last one is how much of the sun does.
    nointerpolation float3 sides[6] : SIDES;
    nointerpolation float sun : SUN;
};

static const float3 sides_of_world[6] = {
    float3(1, 0, 0), float3(-1, 0, 0), float3(0, 1, 0), float3(0, -1, 0), float3(0, 0, 1), float3(0, 0, -1),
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
    } else if (thing.shape == arc || thing.shape == band) {
        // Only as much as the arc needs. Its middle is ahead.
        float outer = thing.half.x + thing.half.y + around;
        float inner = min((thing.half.x - thing.half.y - around) * cos(thing.open), outer * cos(thing.open)) - around;
        float aside = outer * sin(min(thing.open, 1.5708)) + around;
        away = float2(corner.x < 0 ? inner : outer, corner.y * aside);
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
    output.sun = 0;
    for (int i = 0; i < 6; i++) output.sides[i] = 0;
    // While the world is being loaded nothing of it shines.
    bool has_world = frame.probes != nullptr;
    if (thing.relief != 0 && has_world) {
        output.sun = unshaded(frame.eye, frame.sun_direction);
        for (int i = 0; i < 6; i++) {
            float3 side = sides_of_world[i];
            output.sides[i] = bouncedAround(frame.eye, side) + lamplight(frame.eye, side);
        }
    }
    return output;
}

/// What comes from the side where `direction` points, between the six that are known (ambient cube, McTaggart 2004).
float3 lightFrom(FlatPoint input, float3 direction) {
    float3 part = direction * direction;
    return input.sides[direction.x > 0 ? 0 : 1] * part.x + input.sides[direction.y > 0 ? 2 : 3] * part.y
        + input.sides[direction.z > 0 ? 4 : 5] * part.z;
}

/// A surface in the hands of whoever looks, in the light of the place where they stand. `right` and `up` are those of the thing on the picture.
float3 litSurface(FlatPoint input, float3 color, float4 relief, float2 right, float2 up, float lean) {
    float3 normal = float3(relief.xy * 2 - 1, 0);
    normal.z = sqrt(max(1 - dot(normal.xy, normal.xy), 0.01));
    // Toward its ends the inside of a drum looks back to the middle.
    normal = float3(normal.x * cos(lean) - normal.z * sin(lean), normal.y, normal.z * cos(lean) + normal.x * sin(lean));
    float2 flat_way = right * normal.x + up * normal.y;
    float3 out = normalize(frame.right * flat_way.x + frame.up * flat_way.y - frame.forward * normal.z);

    float rough = max(relief.z, 0.08);
    float metal = saturate(1 - relief.w * 2);
    float shines = saturate(relief.w * 2 - 1);

    float3 mirrored = reflect(frame.forward, out);
    float3 around = lightFrom(input, mirrored);
    // The sky ends at the horizon, and so does its image in something smooth.
    around *= lerp(1, 0.35 + 1.3 * smoothstep(-0.35, 0.35, mirrored.y), 1 - rough);
    float3 between = normalize(frame.sun_direction - frame.forward);
    float square = rough * rough;
    float spread = pow(saturate(dot(out, between)), 2) * (square * square - 1) + 1;
    float3 from_sun = frame.sun_light * input.sun * saturate(dot(out, frame.sun_direction));
    float glint = min(square * square / (3.1416 * spread * spread * 4 * max(rough, 0.2)), 12);

    // Paint mirrors little, and the less the rougher it is.
    float3 mirrors = lerp(0.04 * (1 - rough * 0.8), color, metal);
    // The sides of what is round see mostly itself and what stands beside it.
    float open = lerp(1, smoothstep(0, 0.8, normal.z), metal);
    float3 light = color * (1 - metal) * (lightFrom(input, out) + from_sun) + mirrors * open * (around + from_sun * glint);

    // These shine as bright on the picture, whatever the camera makes of the world.
    float3 near = color * shines * 0.45;
    for (uint i = 0; i < frame.flat_lamp_count; i++) {
        FlatLamp lamp = frame.flat_lamps[i];
        float3 way = float3(lamp.at - input.page, lamp.reach * 0.25);
        float far = length(way) / lamp.reach;
        way = normalize(way);
        float facing = saturate(dot(float3(flat_way, normal.z), way));
        near += lamp.color * (color * (1 - metal) + mirrors * 2) * facing * pow(saturate(1 - far), 2);
    }
    return film(light * frame.adapted.exposure * frame.lens.on_reliefs + near);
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
float4 inPicture(FlatPoint input, Flat thing) {
    float2 at = input.inside;
    float2 uv = at / thing.half * float2(0.5, -0.5) + 0.5;
    Texture2D<float4> shown = pictures[NonUniformResourceIndex(thing.number)];
    uint width, height;
    shown.GetDimensions(width, height);
    float level = shown.CalculateLevelOfDetail(smooth, uv);
    float softest = log2(max(thing.soft / thing.half.y * 0.5 * height, 1));
    float4 color = shown.SampleLevel(smooth, uv, max(level, softest));

    if (thing.relief != 0 && thing.soft == 0) {
        float4 relief = pictures[NonUniformResourceIndex(thing.relief)].SampleLevel(smooth, uv, level);
        float2 up = float2(-thing.along.y, thing.along.x);
        color.rgb = litSurface(input, color.rgb / max(color.a, 1e-3), relief, thing.along, up, 0) * color.a;
    }

    float2 outside = abs(at) - thing.half;
    return color * covered(max(outside.x, outside.y), 0);
}

float4 inBand(FlatPoint input, Flat thing) {
    float far = length(input.inside);
    float2 up = input.inside / max(far, 1e-5);
    // From -1 at the left end of the window to 1 at the right one.
    float across = -atan2(up.y, up.x) / thing.open;
    float lean = asin(clamp(across * sin(thing.seen), -1, 1));
    float along = thing.seen == 0 ? across * 0.5 + 0.5 : (thing.turned + lean) / 6.28319;
    float height = 0.5 - (far - thing.half.x) / thing.half.y * 0.5;

    float2 uv = float2(along, clamp(height, 0.01, 0.99));
    float2 to_right = ddx(uv);
    float2 to_below = ddy(uv);
    float4 color = pictures[NonUniformResourceIndex(thing.number)].SampleGrad(tiled, uv, to_right, to_below);
    if (thing.relief != 0) {
        float4 relief = pictures[NonUniformResourceIndex(thing.relief)].SampleGrad(tiled, uv, to_right, to_below);
        float2 beside = float2(-thing.along.y, thing.along.x);
        float2 up_there = thing.along * up.x + beside * up.y;
        color.rgb = litSurface(input, color.rgb / max(color.a, 1e-3), relief, float2(up_there.y, -up_there.x), up_there, lean) * color.a;
    }

    float past_end = abs(input.inside.y) * cos(thing.open) - input.inside.x * sin(thing.open);
    return color * covered(past_end, thing.soft) * covered(abs(far - thing.half.x) - thing.half.y, 0);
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
    if (thing.shape == picture || thing.shape == band) {
        own = thing.shape == band ? inBand(input, thing) : inPicture(input, thing);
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
