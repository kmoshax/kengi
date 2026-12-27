// What calm water would mirror, for the whole picture at once. Few rays that lie close together cost much less than one for every wave.
__exported import frame;
__exported import water.layout;
import farthest;
import light;
import water.coast;
import water.pixel;
import world;

/// Metres to the farthest thing that the picture before showed around this way.
float farthestOn(float3 way) {
    static const float horizon = 1e4;
    static const int level = 2;

    float4 place = mul(frame.before.view, float4(way, 0));
    float2 on_screen = place.xy / place.w * 0.5 + 0.5;
    if (place.w <= 0 || any(on_screen < 0) || any(on_screen >= 1)) return horizon;

    float farthest = frame.farthest[farthest_before + placeOf(int2(on_screen * partsIn(level)), level)];
    return farthest > 0 ? min(picture_begins / (farthest * place.w), horizon) : horizon;
}

bool isInWater(Sea sea, float3 place) {
    for (uint i = 0; i < sea.body_count; i++) {
        Body body = sea.bodies[i];
        bool is_beside = any(place.xz < body.low) || any(place.xz > body.high);
        if (!is_beside && place.y < levelAt(body, place.xz) + sea.wave_height) return true;
    }
    return false;
}

/// Whether water can be seen on this way, as far as the picture before knows what ends it. The tide may stand higher halfway than at
/// both ends.
bool mayShowWater(Sea sea, float3 way) {
    static const uint places = 4;
    if (frame.before.is_known == 0 || isInWater(sea, frame.eye)) return true;

    float far = farthestOn(way);
    for (uint i = 0; i < places; i++) {
        if (isInWater(sea, frame.eye + way * far / (1 << i))) return true;
    }
    return false;
}

/// Every thread that finds water writes the same.
void askForWaves(Sea sea) {
    sea.square_groups[0] = (square_pixels + square_pixels_at_once - 1) / square_pixels_at_once;
    sea.square_groups[1] = group_count;
    sea.square_groups[2] = 1;
}

/// Four numbers of 16 bits: a colour, and how much of the sky is seen beside it.
Pixel mirroredByCalm(Sea sea, uint2 at) {
    static const float reach = 150;
    static const Pixel only_sky = packed(float4(0, 0, 0, 1));

    float2 on_screen = (float2(at) + 0.5) / calm_side * 2 - 1;
    float3 way = normalize(frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y);
    if (!mayShowWater(sea, way)) return only_sky;
    askForWaves(sea);

    float above = frame.eye.y - sea.calm_level;
    if (way.y > -1e-3 || above < 0) return only_sky;

    float3 from = frame.eye + way * above / -way.y + float3(0, 0.02, 0);
    way.y = -way.y;
    Hit hit = nothingWithin(reach);
    Ray ray = { from, way };
    traceWorld(ray, hit);
    bool is_inside = hit.far == 0 || hit.is_back;
    if (is_inside || hit.far >= reach) return only_sky;

    float3 position = from + way * hit.far + hit.normal * 0.02;
    float sun = saturate(dot(hit.normal, frame.sun_direction));
    if (sun > 0) {
        Hit in_the_way = nothingWithin(reach);
        Ray to_sun = { position, frame.sun_direction };
        traceWorld(to_sun, in_the_way);
        if (in_the_way.far < reach) sun = 0;
    }
    float3 color = hit.color * (frame.sun_light * sun + bounced(position, hit.normal));
    return packed(float4(behindAir(color, way, hit.far), 0));
}

/// What water mirrors toward `way`, with `heaven` where there is only sky. Calm water does it at another place of the picture.
float3 lookedUp(Sea sea, float3 way, float3 heaven) {
    float4 place = mul(frame.view, float4(way.x, -way.y, way.z, 0));
    float2 on_screen = place.xy / max(place.w, 1e-3) * 0.5 + 0.5;
    float4 found = pictures[sea.calm_picture].SampleLevel(smooth, on_screen, 0);
    return found.rgb + heaven * found.a;
}
