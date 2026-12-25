// The sun, lamps and fire, as bright points in an eye, and the light that an eye gathers.
import light;
import sights;

/// A round light in a mirror, from 0 to 1. `size` is the angle from its middle to its edge, and `pixel` that of a pixel.
float spot(float3 mirror, float pixel, float3 to_light, float size) {
    float away = acos(clamp(dot(mirror, to_light), -1, 1));
    // One that is smaller than a pixel is as wide as a pixel, and as much weaker, so that it does not flicker.
    float seen_size = max(size, pixel);
    return smoothstep(seen_size + pixel, seen_size * 0.6, away) * size * size / (seen_size * seen_size);
}

float3 sparks(float3 world, float3 normal, float3 mirror, float2 at) {
    float pixel = length(fwidth(mirror));
    float3 sum = 0;
    float sun = spot(mirror, pixel, frame.sun_direction, 0.10);
    if (sun > 0) sum += frame.sun_light * 6 * sun * sunlit(world, normal, at);

    for (uint i = 0; i < frame.lamp_count; i++) {
        Lamp lamp = frame.lamps[i];
        float3 to_lamp = lamp.position - world;
        float far = length(to_lamp);
        if (far > lamp.reach) continue;
        float light = spot(mirror, pixel, to_lamp / far, max(frame.lamp_radius / far, 0.05));
        if (light > 0) sum += float3(1.0, 0.72, 0.42) * 8 * light * lampSees(i, world, normal);
    }
    for (uint i = 0; i < frame.flash_count; i++) {
        Flash flash = frame.flashes[i];
        float3 to_flash = flash.position - world;
        float far = length(to_flash);
        if (far < flash.reach) sum += flash.color * 2 * spot(mirror, pixel, to_flash / far, 0.12);
    }
    return sum;
}

/// Light that comes in on one side of an eye is gathered by it, and shines on the coloured ring at the other side.
float3 gathered(float3 world, float3 normal, float2 on_eye, float2 at) {
    float3 from_above = bouncedAround(world, float3(0, 1, 0));
    float3 sum = from_above * smoothstep(0.1, 0.9, -on_eye.y);

    float sun = saturate(dot(normal, frame.sun_direction));
    if (sun > 0) sum += frame.sun_light * sun * saturate(-on_eye.y + 0.3) * sunlit(world, normal, at);
    // Nothing shines in the pupil, and little at the dark edge.
    float middle = length(on_eye);
    return sum * smoothstep(0.25, 0.55, middle) * smoothstep(1.0, 0.75, middle);
}
