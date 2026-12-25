// What can be seen in a mirror: the world itself, found by a ray.
import world;
__exported import light;

/// What a mirror would show in this direction.
float3 mirrored(float3 position, float3 direction) {
    if (!is_strong) return lerp(bounced(position, direction), sky(direction), saturate(direction.y * 3));

    static const float reach = 150;
    Hit hit = nothingWithin(reach);
    Ray ray = { position, direction };
    traceWorld(ray, hit);
    if (hit.far >= reach) return heaven(direction);

    float3 hit_position = position + direction * hit.far + hit.normal * 0.02;
    float sun = saturate(dot(hit.normal, frame.sun_direction));
    if (sun > 0) sun *= sunlit(hit_position, hit.normal, float2(0));
    return hazy(hit.color * (frame.sun_light * sun + bounced(hit_position, hit.normal)), direction, hit.far);
}
