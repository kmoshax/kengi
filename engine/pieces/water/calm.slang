// What calm water would mirror, for the whole picture at once. Few rays that lie close together cost much less than one for every wave.
__exported import frame;
__exported import water.layout;
import light;
import water.pixel;
import world;

/// Four numbers of 16 bits: a colour, and how much of the sky is seen beside it.
Pixel mirroredByCalm(Sea sea, uint2 at) {
    static const float reach = 150;

    float2 on_screen = (float2(at) + 0.5) / calm_side * 2 - 1;
    float3 way = normalize(frame.forward + frame.right * on_screen.x * frame.tan_x - frame.up * on_screen.y * frame.tan_y);
    float above = frame.eye.y - sea.calm_level;
    if (way.y > -1e-3 || above < 0) return packed(float4(0, 0, 0, 1));

    float3 from = frame.eye + way * above / -way.y + float3(0, 0.02, 0);
    way.y = -way.y;
    Hit hit = nothingWithin(reach);
    Ray ray = { from, way };
    traceWorld(ray, hit);
    bool is_inside = hit.far == 0;
    if (is_inside || hit.far >= reach) return packed(float4(0, 0, 0, 1));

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
