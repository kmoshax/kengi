// Measures the light at some of the probes.
import noise;
import light;
import box_rays;
import world;

/// The nearest thing along a ray: one of the first `box_count` boxes, or the world.
Hit trace(float3 from, float3 direction, float reach, uint box_count) {
    Hit hit = nothingWithin(reach);
    Ray ray = { from, direction };
    traceBoxes(ray, box_count, hit);
    traceWorld(ray, hit);
    return hit;
}

static const float probe_ray_reach = 200;

/// What a ray from a probe brings back.
float3 lightAlong(float3 from, float3 direction, Hit hit) {
    float3 light;
    if (hit.far >= probe_ray_reach) light = min(sky(direction), 4);
    else {
        float3 position = from + direction * hit.far + hit.normal * 0.01;
        float sun = saturate(dot(hit.normal, frame.sun_direction));
        if (sun > 0) sun *= sunlit(position, hit.normal, 0);
        // Last time's probes light what we hit, so light keeps bouncing.
        light = hit.color * (frame.sun_light * sun + lastingLamplight(position, hit.normal) + bounced(position, hit.normal));
    }
    return light;
}

/// The exact distances to the parts of the level that never move.
void measureWalls(float3 from, inout Probe probe) {
    static const float reach = 100;

    for (int axis = 0; axis < 3; axis++) {
        float3 direction = 0;
        direction[axis] = 1;
        probe.ahead[axis] = trace(from, direction, reach, frame.level).far;
        probe.back[axis] = trace(from, -direction, reach, frame.level).far;
    }
}

/// One of `count` directions that are spread evenly over a ball. `turned` is a different way to turn all of them, from 0 to 1.
float3 spreadDirection(uint i, uint count, float2 turned) {
    float height = 1 - 2 * frac((i + 0.5) / count + turned.y);
    // Turning by the golden angle never repeats a direction.
    float angle = 6.283 * turned.x + i * 2.39996323;
    float radius = sqrt(1 - height * height);
    return float3(cos(angle) * radius, height, sin(angle) * radius);
}

/// The light on open land comes from the sky and from the ground, and nothing is in its way.
[shader("compute")] [numthreads(1, 1, 1)]
void lookAtSky() {
    static const uint direction_count = 256;

    Probe probe = {};
    for (uint i = 0; i < direction_count; i++) {
        float3 direction = spreadDirection(i, direction_count, 0);
        float4 light = float4(min(sky(direction), 4), 0) / direction_count;
        probe.all += light;
        for (int axis = 0; axis < 3; axis++) probe.side[axis] += light * direction[axis] * 3;
    }
    *frame.open = probe;
}

[shader("compute")] [numthreads(16, 1, 1)]
void updateProbes(uint3 id : SV_DispatchThreadID) {
    uint probe_count = frame.grid.x * frame.grid.y * frame.grid.z;
    if (id.x >= min(frame.updates, probe_count)) return;

    uint which = (frame.first + id.x) % probe_count;
    int3 cell = int3(which % frame.grid.x, which / frame.grid.x % frame.grid.y, which / (frame.grid.x * frame.grid.y));
    cell = frame.window + wrapped(cell - frame.window);
    float3 from = frame.corner + cell * frame.spacing;

    // On a weak GPU one long row of rays holds up the whole picture, so it takes fewer and needs more time to settle.
    uint ray_count = is_strong ? 48u : 24u;
    // The same even spread of directions, turned a different way every time.
    float2 turned = float2(hash(float3(which % 977, frame.tick % 1009, 1)), hash(float3(which % 983, frame.tick % 1013, 2)));

    // Light in rgb and distance in w, as in Probe.
    float4 all = 0;
    float4 along_x = 0;
    float4 along_y = 0;
    float4 along_z = 0;
    uint back_sides = 0;
    for (uint i = 0; i < ray_count; i++) {
        float3 direction = spreadDirection(i, ray_count, turned);
        Hit hit = trace(from, direction, probe_ray_reach, frame.traced);
        if (hit.far == 0) {
            // Inside something solid. Without a count nobody uses it.
            frame.probes[which].count = 0;
            frame.probes[which].tag = probeTag(cell);
            return;
        }
        if (hit.is_back) back_sides++;

        float4 found = float4(lightAlong(from, direction, hit), min(hit.far, frame.spacing * 2));
        all += found;
        along_x += found * direction.x * 3;
        along_y += found * direction.y * 3;
        along_z += found * direction.z * 3;
    }
    if (back_sides > ray_count / 4) {
        frame.probes[which].count = 0;
        return;
    }

    Probe probe = frame.probes[which];
    if (probe.tag != probeTag(cell)) probe.count = 0;
    probe.tag = probeTag(cell);

    float mix = max(1 / (probe.count + 1), frame.fresh);
    probe.all = lerp(probe.all, all / ray_count, mix);
    probe.side[0] = lerp(probe.side[0], along_x / ray_count, mix);
    probe.side[1] = lerp(probe.side[1], along_y / ray_count, mix);
    probe.side[2] = lerp(probe.side[2], along_z / ray_count, mix);
    measureWalls(from, probe);
    probe.count = min(probe.count + 1, 1000);
    frame.probes[which] = probe;
}
