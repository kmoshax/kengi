// The light that reaches a point: what bounces, lamps and the sun. And the haze in front of it.
import block_rays;
__exported import sky;

/// Probes move along with the eye, so a cell that leaves on one side comes back on the other.
int3 wrapped(int3 cell) {
    return ((cell % frame.grid) + frame.grid) % frame.grid;
}

uint probeIndex(int3 cell) {
    cell = wrapped(cell);
    return cell.x + frame.grid.x * (cell.y + frame.grid.y * cell.z);
}

/// Tells for which cell a probe was measured. Never 0.
uint probeTag(int3 cell) {
    return ((cell.x & 1023) | (cell.y & 1023) << 10 | (cell.z & 1023) << 20) + 1;
}

/// How much one probe counts at a point. `share` is how near it is along x, y and z, from 0 to 1.
[ForceInline] // Otherwise every probe is read twice.
float probeWeight(Probe probe, float3 from_probe, float3 normal, float3 share) {
    float far = max(length(from_probe), 1e-3);
    from_probe /= far;
    float weight = share.x * share.y * share.z + 1e-4;

    // A probe behind the surface cannot light it.
    float facing = dot(-from_probe, normal) * 0.5 + 0.5;
    weight *= facing > 0.5 ? facing * facing : 1e-3;

    float open = probe.all.w + from_probe.x * probe.side[0].w + from_probe.y * probe.side[1].w + from_probe.z * probe.side[2].w;
    float seen = saturate(1 - (far - open) / (0.4 * frame.spacing));

    // A flat wall between the probe and the point.
    float3 way = from_probe * far;
    float3 room = select(way > 0, probe.ahead, probe.back);
    float3 past = saturate((abs(way) - room) * 12);
    return weight * max(max(seen * seen, 0.05) * (1 - past.x) * (1 - past.y) * (1 - past.z), 1e-5);
}

/// Bounced light on a surface, from the eight probes around it. Probes behind a wall count for almost nothing.
float3 bounced(float3 position, float3 normal) {
    static const float least_weight = 1e-7;

    float3 in_grid = (position + normal * frame.spacing * 0.25 - frame.corner) / frame.spacing;
    int3 base = int3(floor(in_grid));
    float3 inside = in_grid - base;

    float3 sum = 0;
    float total = 0;
    for (int i = 0; i < 8; i++) {
        int3 offset = int3(i & 1, i >> 1 & 1, i >> 2);
        int3 cell = clamp(base + offset, frame.window, frame.window + frame.grid - 1);
        Probe probe = frame.probes[probeIndex(cell)];

        float3 from_probe = position + normal * 0.05 - (frame.corner + cell * frame.spacing);
        float weight = probeWeight(probe, from_probe, normal, lerp(1 - inside, inside, offset));
        if (probe.count == 0 || probe.tag != probeTag(cell)) weight = 0;

        float3 by_direction = normal.x * probe.side[0].rgb + normal.y * probe.side[1].rgb + normal.z * probe.side[2].rgb;
        sum += weight * max(0, probe.all.rgb + by_direction * (2.0 / 3.0));
        total += weight;
    }

    // Nobody measured the light here, so guess: a little of the sky, and less under roofs.
    if (frame.cells != nullptr && total <= least_weight) {
        return lerp(float3(0.34, 0.28, 0.20), float3(0.55, 0.72, 0.95), normal.y * 0.5 + 0.5);
    }
    return total > least_weight ? sum / total : lerp(float3(0.05, 0.045, 0.04), float3(0.16, 0.18, 0.21), normal.y * 0.5 + 0.5);
}

/// Small lamps on walls and ceilings. They reach only a few metres.
float3 lamplight(float3 position, float3 normal) {
    // From the middle of a lamp block to its farthest corner.
    static const float lamp_block_radius = 0.87;

    float3 sum = 0;
    for (uint i = 0; i < frame.lamp_count; i++) {
        Lamp lamp = frame.lamps[i];
        float3 to_lamp = lamp.position - position;
        float far_squared = dot(to_lamp, to_lamp);
        float edge = 1 - far_squared / (lamp.reach * lamp.reach);
        if (edge <= 0) continue;

        float far = sqrt(far_squared);
        to_lamp /= far;
        if (frame.cells != nullptr) {
            // A lamp block does not shine through walls.
            if (dot(normal, to_lamp) <= 0) continue;
            Hit wall = nothingWithin(far - lamp_block_radius);
            traceLand(position + normal * 0.02, to_lamp, wall);
            if (wall.color != 0) continue;
        }

        far *= far;
        sum += float3(1.0, 0.72, 0.42) * 6 * saturate(dot(normal, to_lamp)) * edge * edge / (far + 0.3);
    }
    return sum;
}

/// How much of the sun or the moon reaches a point, from 0 to 1.
float sunlit(float3 position, float3 normal, float2 pixel) {
    float4 in_shadow_map = mul(frame.sun, float4(position + normal * 0.04, 1));
    float2 uv = in_shadow_map.xy * 0.5 + 0.5;
    if (any(uv < 0) || any(uv > 1)) {
        // Far away there is no shadow map, but blocks are quick to look through.
        if (frame.cells == nullptr) return 1;
        Hit hit = nothingWithin(200);
        traceLand(position + normal * 0.05, frame.sun_direction, hit);
        return hit.color == 0 ? 1 : 0;
    }

    // Samples in a disc, turned differently at each pixel to hide the pattern (interleaved gradient noise).
    float first_angle = 6.283 * frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
    float light = 0;
    int sample_count = frame.strong != 0 ? 16 : 6;
    for (int i = 0; i < sample_count; i++) {
        float radius = sqrt((i + 0.5) / sample_count) * 2.2;
        float angle = first_angle + i * 2.39996;
        float2 offset = float2(cos(angle), sin(angle)) * radius * frame.shadow_texel;
        light += textures[shadow_map].SampleCmpLevelZero(compare, uv + offset, in_shadow_map.z);
    }
    return light / sample_count;
}

uint kindAtEye() {
    return cellAt(int3(floor(frame.eye - landCorner())));
}

bool eyeIsUnderWater() {
    if (frame.cells == nullptr) return false;
    uint which = kindAtEye();
    return which != 0 && frame.kinds[which].surface == water;
}

/// Dust in the air hides what is far away. Under water that happens much sooner.
float3 hazy(float3 color, float3 direction, float far) {
    if (eyeIsUnderWater()) {
        float light = daylight() + 0.03;
        return lerp(frame.kinds[kindAtEye()].color * 0.7 * light, color * float3(0.55, 0.9, 0.95), exp(-far * 0.13));
    }
    return lerp(sky(direction), color, exp(-max(far - 15, 0) * frame.haze));
}
