// What can be seen in a mirror: the world itself, found by a ray.
import weather;
import world;
__exported import light;

/// What a ray found, in the light that falls on it there.
float3 lightOf(Hit hit, float3 position) {
    float sun = saturate(dot(hit.normal, frame.sun_direction));
    if (sun > 0) sun *= sunlit(position, hit.normal, float2(0));
    return weatheredColor(hit.color, hit.normal, position) * (frame.sun_light * sun + bounced(position, hit.normal));
}

/// The same where rays cost too much: the sky above, and below it what comes from there on average.
float3 mirroredRoughly(Probe around, float3 direction) {
    return lerp(lightOfProbe(around, direction), sky(direction), saturate(direction.y * 3));
}

/// What a mirror would show in this direction.
float3 mirrored(float3 position, float3 direction) {
    if (!is_strong) return mirroredRoughly(probeBeside(position, direction), direction);

    static const float reach = 150;
    Hit hit = nothingWithin(reach);
    Ray ray = { position, direction };
    traceWorld(ray, hit);
    if (hit.far >= reach) return heaven(direction);
    return hazy(lightOf(hit, position + direction * hit.far + hit.normal * 0.02), direction, hit.far);
}
