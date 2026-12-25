// The light that reaches a point: what bounces, lamps and the sun. And the haze in front of it.
import murk;
import shadows;
import sights;
import world;
__exported import sky;

/// Probes move along with the eye, so a cell that leaves on one side comes back on the other.
int3 wrapped(int3 cell) {
    // On a GPU the remainder of a negative number can be anything. The half keeps whole numbers away from the edge of rounding.
    int3 rounds = int3(floor((cell + 0.5) / frame.grid));
    return cell - rounds * frame.grid;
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
    weight *= facing >= 0.5 ? facing * facing : 1e-3;

    float open = probe.all.w + from_probe.x * probe.side[0].w + from_probe.y * probe.side[1].w + from_probe.z * probe.side[2].w;
    float seen = saturate(1 - (far - open) / (0.4 * frame.spacing));

    // A flat wall between the probe and the point.
    float3 way = from_probe * far;
    float3 room = select(way > 0, probe.ahead, probe.back);
    float3 past = saturate((abs(way) - room) * 12);
    return weight * max(max(seen * seen, 0.05) * (1 - past.x) * (1 - past.y) * (1 - past.z), 1e-5);
}

/// How far a place is beyond the probes, from 0 to 1. Below them there are only caves, which have nothing of the open land.
float beyondProbes(float3 in_grid) {
    static const float steps = 4;

    float3 past_first = frame.window - in_grid;
    float3 past_last = in_grid - (frame.window + frame.grid - 1);
    float past = max(max(max(past_first.x, past_first.z), max(past_last.x, past_last.z)), past_last.y);
    return smoothstep(0, 1, (past + frame.border) / steps);
}

void add(inout Probe sum, Probe probe, float share) {
    sum.all += probe.all * share;
    for (int axis = 0; axis < 3; axis++) sum.side[axis] += probe.side[axis] * share;
}

/// What a probe at this place would know, from the eight around it. Probes behind a wall count for almost nothing, and `side` is the side
/// of the wall where the place is, or nothing where there is no wall.
Probe probeBeside(float3 position, float3 side) {
    static const float least_weight = 1e-7;
    // Where no probe could look around, not much of the sky is seen.
    static const float seen_from_inside = 0.25;

    float3 in_grid = (position + side * frame.spacing * 0.25 - frame.corner) / frame.spacing;
    float beyond = beyondProbes(in_grid);
    if (beyond == 1) return *frame.open;

    int3 base = int3(floor(in_grid));
    float3 inside = in_grid - base;

    Probe sum = {};
    float total = 0;
    for (int i = 0; i < 8; i++) {
        int3 offset = int3(i & 1, i >> 1 & 1, i >> 2);
        int3 cell = clamp(base + offset, frame.window, frame.window + frame.grid - 1);
        Probe probe = frame.probes[probeIndex(cell)];

        float3 from_probe = position + side * 0.05 - (frame.corner + cell * frame.spacing);
        float weight = probeWeight(probe, from_probe, side, lerp(1 - inside, inside, offset));
        if (probe.count == 0 || probe.tag != probeTag(cell)) weight = 0;

        add(sum, probe, weight);
        total += weight;
    }

    Probe here = {};
    if (total > least_weight) add(here, sum, (1 - beyond) / total);
    else add(here, *frame.open, (1 - beyond) * seen_from_inside);
    add(here, *frame.open, beyond);
    return here;
}

/// Bounced light on a surface of the world.
float3 bounced(float3 position, float3 normal) {
    return lightOfProbe(probeBeside(position, normal), normal);
}

/// Bounced light on something small that stands free. All probes around it count the same for each side of it.
float3 bouncedAround(float3 position, float3 normal) {
    return lightOfProbe(probeBeside(position, float3(0)), normal);
}

/// Small lamps on walls and ceilings. They reach only a few metres.
float3 lamplight(float3 position, float3 normal) {
    float3 sum = 0;
    for (uint i = 0; i < frame.lamp_count; i++) {
        Lamp lamp = frame.lamps[i];
        float3 to_lamp = lamp.position - position;
        float far_squared = dot(to_lamp, to_lamp);
        float edge = 1 - far_squared / (lamp.reach * lamp.reach);
        if (edge <= 0) continue;

        float far = sqrt(far_squared);
        to_lamp /= far;
        if (dot(normal, to_lamp) <= 0) continue;
        float seen = lampSees(i, position, normal);
        if (seen == 0) continue;

        Ray ray = { position + normal * 0.02, to_lamp };
        ray.only_changing = frame.sights != nullptr;
        if (!isFree(ray, far - frame.lamp_radius)) continue;

        sum += float3(1.0, 0.72, 0.42) * 6 * seen * dot(normal, to_lamp) * edge * edge / (far_squared + 0.3);
    }
    return sum;
}

/// What shines for a moment only, such as fire. It is never far away.
float3 flashlight(float3 position, float3 normal) {
    float3 sum = 0;
    for (uint i = 0; i < frame.flash_count; i++) {
        Flash flash = frame.flashes[i];
        float3 to_flash = flash.position - position;
        float far_squared = dot(to_flash, to_flash);
        float edge = 1 - far_squared / (flash.reach * flash.reach);
        if (edge <= 0) continue;

        float far = sqrt(far_squared);
        to_flash /= max(far, 1e-3);
        float facing = dot(normal, to_flash);
        if (facing <= 0) continue;

        Ray ray = { position + normal * 0.02, to_flash };
        if (!isFree(ray, far - 0.05)) continue;
        sum += flash.color * facing * edge * edge / (far_squared + 0.5);
    }
    return sum;
}

/// How much of the sun or the moon reaches a point, from 0 to 1.
float sunlit(float3 position, float3 normal, float2 pixel) {
    return unshaded(position, normal);
}

/// What the eye sees of something so far away. In murk nothing is left of it very soon.
float3 hazy(float3 color, float3 direction, float far) {
    if (isInMurk(direction)) return murky(color, direction, far);
    return behindAir(color, direction, far);
}
