// Panes of glass, with what they mirror.
__exported import materials;
import mirror;
import noise;

/// Light turns back at both sides of a pane.
float mirroredByPane(float3 normal, float3 to_eye) {
    return 0.08 + 0.92 * grazing(normal, to_eye);
}

/// What a pane shows of the world in front of it, and a spark of the sun.
float3 shownByPane(float3 world, float3 flat_normal, float3 normal, float3 to_eye) {
    float3 way = reflect(-to_eye, normal);
    way -= flat_normal * min(0, 2 * dot(way, flat_normal));
    return mirrored(world + flat_normal * 0.02, way);
}

float3 sparkOnPane(float3 world, float3 flat_normal, float3 normal, float3 to_eye, float2 pixel) {
    float light = saturate(dot(normal, frame.sun_direction));
    if (light <= 0 || dot(flat_normal, frame.sun_direction) <= 0) return 0;
    float3 spark = 3.14159 * shine(normal, to_eye, frame.sun_direction, 0.12, float3(0.08));
    return spark * frame.sun_light * light * sunlit(world, flat_normal, pixel);
}

/// The same as `lit`, for a look that can be a pane, or shine.
float3 litBehindGlass(float3 world, float3 flat_normal, Look look, float3 to_eye, float2 pixel) {
    float3 light = lit(world, flat_normal, look.normal, to_eye, look.surface, pixel, look.shade) + look.shining;
    if (look.glass <= 0) return light;

    float3 shown = shownByPane(world, flat_normal, look.normal, to_eye);
    float3 spark = sparkOnPane(world, flat_normal, look.normal, to_eye, pixel);
    return lerp(light, shown, look.glass * mirroredByPane(look.normal, to_eye)) + spark * look.glass;
}

/// A pane through which one looks: its colour, and how much it hides. `metres` goes to the right and up along it.
float4 clearPane(float3 tint, Place place, float2 metres, float3 to_eye, float2 pixel) {
    float pixel_size = max(length(place.to_right), length(place.to_below));
    Laid laid = { metres, ddx(metres), ddy(metres) };
    float3 normal = risen(place.normal, waysOf(place, laid).rise(slopeOfGlass(metres, pixel_size)));
    float share = mirroredByPane(normal, to_eye);
    float spots = softNoise(metres * 3, pixel_size * 3);
    float dust = 0.05 + 0.15 * spots * spots;

    float3 on_it = 0.25 * tint * (bounced(place.world, normal)
        + frame.sun_light * saturate(dot(normal, frame.sun_direction)) * sunlit(place.world, place.normal, pixel));
    float3 shown = shownByPane(place.world, place.normal, normal, to_eye);
    float hides = share + dust * (1 - share);
    float3 color = shown * share + on_it * dust * (1 - share) + sparkOnPane(place.world, place.normal, normal, to_eye, pixel);
    return float4(color / hides, hides);
}
