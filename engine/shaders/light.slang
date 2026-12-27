// The light that reaches a point: what bounces, lamps and the sun. And the haze in front of it.
__exported import gloss;
import murk;
import shadows;
import lamp_cells;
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

/// How much one probe counts at a point. `share` is how near it is along x, y and z, from 0 to 1. Whether it sees the point is known to
/// about `soft` metres.
[ForceInline] // Otherwise every probe is read twice.
float probeWeight(Probe probe, float3 from_probe, float3 normal, float3 share, float soft) {
    float far = max(length(from_probe), 1e-3);
    from_probe /= far;
    float weight = share.x * share.y * share.z + 1e-4;

    // A probe behind the surface cannot light it.
    float facing = dot(-from_probe, normal) * 0.5 + 0.5;
    weight *= facing >= 0.5 ? facing * facing : 1e-3;

    float open = probe.all.w + from_probe.x * probe.side[0].w + from_probe.y * probe.side[1].w + from_probe.z * probe.side[2].w;
    float seen = saturate(1 - (far - open) / soft);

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

/// Probes added together, each as much as it counts.
struct Gathered {
    Probe sum;
    float total;

    /// Asks the eight probes around a place, of which only every `step`-th counts, and trusts them so much. Gives which share of them has not
    /// measured yet.
    [mutating]
    float ask(float3 position, float3 side, int step, float trust) {
        float3 in_front = position + side * frame.spacing * step * 0.25;
        float3 in_grid = (in_front - frame.corner) / (frame.spacing * step);
        int3 base = int3(floor(in_grid));
        float3 inside = in_grid - base;

        float unknown = 0;
        for (int i = 0; i < 8; i++) {
            int3 offset = int3(i & 1, i >> 1 & 1, i >> 2);
            int3 cell = clamp((base + offset) * step, frame.window, frame.window + frame.grid - 1);
            float3 share = lerp(1 - inside, inside, offset);
            Probe probe = frame.probes[probeIndex(cell)];
            if (probe.tag != probeTag(cell)) {
                if (probe.tag != (probeTag(cell) | inside_something)) unknown += share.x * share.y * share.z;
                continue;
            }

            float3 from_probe = position + side * 0.05 - (frame.corner + cell * frame.spacing);
            float weight = trust * probeWeight(probe, from_probe, side, share, 0.4 * frame.spacing * step);
            add(sum, probe, weight);
            total += weight;
        }
        return unknown;
    }
};

/// What a probe at this place would know, from those around it. Probes behind a wall count for almost nothing, and `side` is the side of
/// the wall where the place is, or nothing where there is no wall.
Probe probeBeside(float3 position, float3 side) {
    static const float least_weight = 1e-10;
    // Where no probe could look around, not much of the sky is seen.
    static const float seen_from_inside = 0.25;

    float beyond = beyondProbes((position - frame.corner) / frame.spacing);
    if (beyond == 1) return *frame.open;

    // At the foot of a wall all eight can be beyond it or inside furniture. Then those farther apart know more, on this side of the wall.
    static const float enough = 3e-2;
    Gathered found = {};
    float trust = 1;
    for (int step = 1; step <= coarsest_step && trust > 0; step *= 2) {
        float unknown = found.ask(position, side, step, trust);
        trust = max(enough - found.total, unknown);
    }

    Probe here = {};
    if (found.total > least_weight) add(here, found.sum, (1 - beyond) / found.total);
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

/// What a lamp sends to a place, before anything stands in its way.
struct FromLamp {
    /// What falls on a surface there that is turned like this.
    float3 arriving;
    float3 way;
    float far;
};

FromLamp lightOfLamp(Lamp lamp, float3 position, float3 normal) {
    float3 to_lamp = lamp.position - position;
    float far_squared = dot(to_lamp, to_lamp);
    float far = max(sqrt(far_squared), 1e-3);
    to_lamp /= far;

    float edge = saturate(1 - far_squared / (lamp.reach * lamp.reach));
    float share = saturate(dot(normal, to_lamp)) * edge * edge;
    // The edge of a cone is soft.
    if (lamp.narrow > -1) share *= smoothstep(lamp.narrow, lerp(lamp.narrow, 1, 0.3), -dot(to_lamp, lamp.ahead));
    return { lamp.color * share / (far_squared + lamp.width * lamp.width), to_lamp, far };
}

float brightest(float3 light) {
    return max(light.r, max(light.g, light.b));
}

/// What light falls on.
struct Lit {
    float3 position;
    float3 normal;
    float3 to_eye;
    float rough = 1;
    /// What it mirrors from straight ahead.
    float3 straight = 0;
};

struct FromLamps {
    /// What falls on the surface, and what it mirrors of that to the eye.
    float3 arriving;
    float3 shining;

    [mutating] void add(Lamp lamp, FromLamp light, Lit lit, float share) {
        // A lamp has a size, so what mirrors it shows it wider than a point (Brian Karis, "Real Shading in Unreal Engine 4", 2013).
        float spread = sqrt(saturate(lit.rough * lit.rough + lamp.radius / (2 * light.far)));
        arriving += share * light.arriving;
        shining += share * 3.14159 * light.arriving * shine(lit.normal, lit.to_eye, light.way, spread, lit.straight);
    }
};

/// Lamps that rays have to look for.
struct Sought {
    static const uint most = 8;

    uint lamps[most] = {};
    uint count = 0;

    /// Whether there is still room for one more.
    [mutating] bool add(uint lamp) {
        if (count == most) return false;
        lamps[count++] = lamp;
        return true;
    }
};

/// Whether nothing stands between a surface and a lamp, or nothing that changes.
bool isLit(Lamp lamp, Lit lit, float far, bool only_changing) {
    float3 from = inFrontOf(lit.position, lit.normal, far);
    float3 to_lamp = lamp.position - from;
    Ray ray = { from, normalize(to_lamp) };
    ray.only_changing = only_changing;
    return isFree(ray, length(to_lamp) - lamp.radius);
}

/// Beside so much light every lamp is faint.
static const float endless_light = 1e9;

/// The light of all lamps before number `end` that reach a place. `around` is how bright it is there anyway: beside that nobody sees where
/// the shadow of a much fainter lamp ends, so it is enough to know roughly whether something stands in its way.
FromLamps lightOfLamps(Lit lit, uint end, float around) {
    static const float faint = 0.05;
    /// Beside the sun nobody sees that a lamp is on. It gets less until it is nothing, so no edge shows where that is.
    static const float unseen = 0.008;

    FromLamps sum = {};
    Sought sought = {};
    // What moves throws a shadow in the light of the strongest lamp only. In all others it could hardly be seen.
    uint strongest = 0;
    float most = 0;

    LampList near = lampsNear(lit.position);
    if (around < endless_light && near.most < unseen * around * light_steps) return sum;

    uint place = near.first;
    while (place != 0) {
        LampNode node = frame.lamp_nodes[place];
        place = node.next;
        if (node.lamp >= end) continue;

        Lamp lamp = frame.lamps[node.lamp];
        FromLamp light = lightOfLamp(lamp, lit.position, lit.normal);
        float strength = brightest(light.arriving);
        float shows = around == endless_light ? 1 : saturate(strength / max(unseen * around, 1e-9) - 1);
        if (strength * shows <= 0) continue;

        float3 in_front = inFrontOf(lit.position, lit.normal, light.far);
        Passed passed = { 1, true };
        if (is_strong) passed = passedWalls(lamp, in_front);
        else passed.share = passedWallsSoftly(lamp, in_front);
        if (!passed.is_exact && sought.add(node.lamp)) continue;
        if (passed.share == 0) continue;

        sum.add(lamp, light, lit, passed.share * shows);
        if (passed.is_exact && strength > most) {
            most = strength;
            strongest = node.lamp;
        }
    }
    // Without rays the edges of what a lamp lights are a little softer, and what moves throws no shadow there.
    if (!is_strong) return sum;
    if (most > 0) {
        Lamp lamp = frame.lamps[strongest];
        FromLamp light = lightOfLamp(lamp, lit.position, lit.normal);
        if (!isLit(lamp, lit, light.far, true)) sum.add(lamp, light, lit, -1);
    }

    // These rays start here and not in the loop above, because pixels beside each other wait for each other's rays.
    for (uint i = 0; i < sought.count; i++) {
        Lamp lamp = frame.lamps[sought.lamps[i]];
        FromLamp light = lightOfLamp(lamp, lit.position, lit.normal);
        bool is_faint = brightest(light.arriving) < faint * (around + brightest(sum.arriving));
        if (is_faint && lamp.sights != nullptr) {
            sum.add(lamp, light, lit, 0.5);
        } else if (isLit(lamp, lit, light.far, false)) {
            sum.add(lamp, light, lit, 1);
        }
    }
    return sum;
}

/// The light of lamps on something small, where nobody sees a shadow end.
float3 lamplight(float3 position, float3 normal) {
    return lightOfLamps({ position, normal, normal }, frame.lamp_count, endless_light).arriving;
}

/// Without what only flashes. Whoever remembers light must not remember that.
float3 lastingLamplight(float3 position, float3 normal) {
    return lightOfLamps({ position, normal, normal }, frame.lasting_lamps, endless_light).arriving;
}

/// How much of the sun or the moon reaches a point, from 0 to 1.
float sunlit(float3 position, float3 normal, float2 pixel) {
    return unshaded(position, normal);
}

/// What is left of the `light` that `unshaded` gave a solid surface. A shadow map cannot tell things apart that are only a few of its texels
/// away from each other, and at the edge of a shadow it also looks past walls. So light would come in between a wall and its ceiling,
/// unless a ray looks as far as the map cannot be believed. A weak card has no time for that.
float whereThingsTouch(float light, float3 position, float3 normal) {
    static const float unknown_texels = 24;
    static const int last_map = 2;
    static const float out_of_the_world = 300;

    if (!is_strong || light <= 0) return light;
    int map = finestShadowMap(position).map;
    bool is_edge = light < 1;
    if (map > last_map && !is_edge) return light;

    static const float in_front = 0.005;
    Ray ray = { position + normal * in_front, frame.sun_direction };
    ray.any = true;
    ray.only_exact = true;
    float reach = is_edge ? out_of_the_world : unknown_texels * shadowTexel(map);
    Hit hit = nothingWithin(reach);
    traceWorld(ray, hit);
    return hit.far < reach ? 0 : light;
}

/// What the eye sees of something so far away. In murk nothing is left of it very soon.
float3 hazy(float3 color, float3 direction, float far) {
    if (isInMurk(direction)) return murky(color, direction, far);
    return behindAir(color, direction, far);
}
