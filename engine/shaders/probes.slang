// Measures the light at some of the probes.
import noise;
import light;
import box_rays;
import weather;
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
        light = weatheredColor(hit.color, hit.normal, position) * (frame.sun_light * sun + lastingLamplight(position, hit.normal) + bounced(position, hit.normal));
    }
    return light;
}

/// One of `count` directions that are spread evenly over a ball. `turned` is a different way to turn all of them, from 0 to 1.
float3 spreadDirection(uint i, uint count, float2 turned) {
    float height = 1 - 2 * frac((i + 0.5) / count + turned.y);
    // Turning by the golden angle never repeats a direction.
    float angle = 6.283 * turned.x + i * 2.39996323;
    float radius = sqrt(1 - height * height);
    return float3(cos(angle) * radius, height, sin(angle) * radius);
}

static const uint looking_together = 64;
groupshared Probe looked[looking_together];

/// The light on open land comes from the sky and from the ground, and nothing is in its way. Many threads look in a few directions each.
[shader("compute")] [numthreads(looking_together, 1, 1)]
void lookAtSky(uint thread : SV_GroupIndex) {
    static const uint direction_count = 256;

    Probe own = {};
    for (uint i = thread; i < direction_count; i += looking_together) {
        float3 direction = spreadDirection(i, direction_count, 0);
        float4 light = float4(min(sky(direction), 4), 0) / direction_count;
        own.all += light;
        for (int axis = 0; axis < 3; axis++) own.side[axis] += light * direction[axis] * 3;
    }
    looked[thread] = own;
    GroupMemoryBarrierWithGroupSync();
    if (thread != 0) return;

    Probe probe = {};
    for (uint i = 0; i < looking_together; i++) {
        probe.all += looked[i].all;
        for (int axis = 0; axis < 3; axis++) probe.side[axis] += looked[i].side[axis];
    }
    *frame.open = probe;
}

/// One of the cells that fill a box, row after row.
int3 cellOf(uint which, int3 count) {
    return int3(which % count.x, which / count.x % count.y, which / (count.x * count.y));
}

/// Which of the probes around the eye it is the turn of. Each of `updates` has some of them for itself, and takes the one that was measured
/// the fewest times, or longest ago. When few are measured in each picture, each has more than one thread can look through in time. Then it
/// goes on where it ended in the last picture.
int3 nearCell(uint turn, uint updates) {
    static const uint most_choices = 48;
    uint count = frame.near_count.x * frame.near_count.y * frame.near_count.z;
    uint own_count = (count - turn + updates - 1) / updates;
    uint choices = min(own_count, most_choices);
    uint first = own_count > most_choices ? frame.tick * most_choices % own_count : 0;
    int3 chosen = 0;
    uint least = 0xffffffff;
    for (uint i = 0; i < choices; i++) {
        int3 cell = frame.near + cellOf(turn + (first + i) % own_count * updates, frame.near_count);
        uint measured = isOf(frame.probes[probeIndex(cell)].tag, cell) ? frame.probes[probeIndex(cell)].measured : 0;
        if (measured >= least) continue;

        least = measured;
        chosen = cell;
    }
    return chosen;
}

/// Whether a probe was measured for this cell, inside something or not.
bool isOf(uint tag, int3 cell) {
    return (tag & ~inside_something) == probeTag(cell);
}

bool isNear(int3 cell) {
    return all(cell >= frame.near) && all(cell < frame.near + frame.near_count);
}

/// To each of its six sides a probe looks for a wall that never moves: straight ahead, and a little to four directions beside that. Only a
/// wall stops all of them equally far away, and a pipe or a stair does not.
static const uint side_count = 6;
static const uint rays_to_side = 5;
static const uint wall_rays = side_count * rays_to_side;
/// Walls stay where they are unless somebody builds, so a probe that knows them seldom looks for them again.
static const uint turns_between_walls = 8;
static const uint most_rays = 48;
/// On a weak GPU many rays hold up the whole picture, so it takes fewer and needs more time to settle.
static const uint ray_count = is_strong ? most_rays : 24;

// One group measures one probe, and each of its threads follows one ray. If a thread followed all of them, the whole GPU would wait for the
// one that has the longest way.
groupshared int3 cell;
groupshared bool is_wanted;
groupshared bool looks_for_walls;
/// Light in rgb and distance in w, as in Probe.
groupshared float4 brought[most_rays];
groupshared float walls[wall_rays];
groupshared uint back_sides;
groupshared uint is_inside;

[shader("compute")] [numthreads(wall_rays + most_rays, 1, 1)]
void updateProbes(uint3 group : SV_GroupID, uint thread : SV_GroupIndex) {
    if (thread == 0) choose(group.x);
    GroupMemoryBarrierWithGroupSync();
    if (!is_wanted) return;

    uint which = probeIndex(cell);
    float3 from = frame.corner + cell * frame.spacing;
    // The same even spread of directions, turned a different way every time.
    float2 turned = float2(hash(float3(which % 977, frame.tick % 1009, 1)), hash(float3(which % 983, frame.tick % 1013, 2)));

    if (thread < wall_rays) {
        if (looks_for_walls) walls[thread] = roomToSide(from, thread / rays_to_side, thread % rays_to_side);
    } else if (thread < wall_rays + ray_count) follow(from, spreadDirection(thread - wall_rays, ray_count, turned), thread - wall_rays);
    GroupMemoryBarrierWithGroupSync();

    if (thread == 0) learn(frame.probes[which], turned);
}

void choose(uint turn) {
    back_sides = 0;
    is_inside = 0;
    is_wanted = true;
    chooseCell(turn);

    uint which = probeIndex(cell);
    looks_for_walls = frame.probes[which].tag != probeTag(cell) || (which + frame.tick) % turns_between_walls == 0;
}

void chooseCell(uint turn) {
    if (turn < frame.near_updates) {
        cell = nearCell(turn, frame.near_updates);
        return;
    }

    int3 count = (frame.grid + frame.far_step - 1) / frame.far_step;
    cell = frame.window + cellOf(frame.far_first + turn - frame.near_updates, count) * frame.far_step;
    // Those around the eye have their own turn, and none may be measured twice at the same time.
    is_wanted = frame.near_updates == 0 || !isNear(cell);
}

/// How far one ray to a side comes in that direction.
float roomToSide(float3 from, uint side, uint ray) {
    static const float reach = 100;
    static const float2 beside[rays_to_side] = { float2(0, 0), float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };
    static const float tilt = 0.6;

    uint axis = side / 2;
    float3 direction = 0;
    direction[axis] = side % 2 == 0 ? 1 : -1;
    direction[(axis + 1) % 3] = beside[ray].x * tilt;
    direction[(axis + 2) % 3] = beside[ray].y * tilt;
    direction = normalize(direction);
    return trace(from, direction, reach, frame.level).far * abs(direction[axis]);
}

/// How far a wall on a side is away, if there is one.
float wallAtSide(uint side) {
    float farthest = 0;
    for (uint i = 0; i < rays_to_side; i++) farthest = max(farthest, walls[side * rays_to_side + i]);
    return farthest;
}

void follow(float3 from, float3 direction, uint ray) {
    Hit hit = trace(from, direction, probe_ray_reach, frame.traced);
    if (hit.far == 0) InterlockedOr(is_inside, 1);
    if (hit.is_back) InterlockedAdd(back_sides, 1);
    brought[ray] = float4(lightAlong(from, direction, hit), min(hit.far, frame.spacing * coarsest_step));
}

/// Adds what all rays brought to what the probe knew.
void learn(inout Probe probe, float2 turned) {
    if (!isOf(probe.tag, cell)) probe.measured = 0;
    uint times = min((probe.measured >> measured_times) + 1, most_times);
    probe.measured = times << measured_times | (frame.tick & ((1 << measured_times) - 1));

    if (is_inside != 0 || back_sides > ray_count / 4) {
        probe.tag = probeTag(cell) | inside_something;
        return;
    }

    // Whoever stood in something knows nothing yet.
    bool is_known = probe.tag == probeTag(cell);
    float mix = is_known ? max(1.0 / times, frame.fresh) : 1;
    probe.tag = probeTag(cell);

    Probe now = {};
    for (uint i = 0; i < ray_count; i++) {
        float3 direction = spreadDirection(i, ray_count, turned);
        float4 light = brought[i] / ray_count;
        now.all += light;
        for (int axis = 0; axis < 3; axis++) now.side[axis] += light * direction[axis] * 3;
    }
    probe.all = lerp(probe.all, now.all, mix);
    for (int axis = 0; axis < 3; axis++) {
        probe.side[axis] = lerp(probe.side[axis], now.side[axis], mix);
        if (!looks_for_walls) continue;
        probe.ahead[axis] = wallAtSide(axis * 2);
        probe.back[axis] = wallAtSide(axis * 2 + 1);
    }
}
