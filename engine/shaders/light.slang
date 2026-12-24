// Light: probes for what bounces, lamps, the sun's shadow, and haze.

struct Hit {
    float far;
    float3 normal;
    /// What was hit: 0 for nothing, one of the marks below, or the colour of a box.
    uint color;
};

/// The back of a triangle, so the ray began inside a wall.
static const uint back_side = 0xffffffffu;
/// The lower bits are the material of a triangle, or the kind of a block.
static const uint map_mark = 0x80000000u;
static const uint block_mark = 0x40000000u;

Hit nothingWithin(float far) {
    return { far, float3(0), 0 };
}

/// The colour for `Hit.color`, or for a box to draw.
float3 paint(uint color) {
    if (color == back_side) return 0;
    if ((color & (map_mark | block_mark)) == block_mark) return frame.kinds[color & 255].color * 0.85;
    if ((color & map_mark) != 0) return frame.materials[color & 0xffffff].tint * 0.85;
    return pow(float3(color & 255, color >> 8 & 255, color >> 16 & 255) / 255, 2.2);
}

static const float out_of_reach = 1e30;
/// A little less, to compare with.
static const float nearly_out_of_reach = 1e29;

/// How far along a ray a node begins, or `out_of_reach`. `inverse` is 1 / direction.
float distanceToNode(Node node, float3 from, float3 inverse, float far) {
    float3 to_low = (node.low - from) * inverse;
    float3 to_high = (node.high - from) * inverse;
    float3 enters = min(to_low, to_high);
    float3 leaves = max(to_low, to_high);

    float enter = max(max(max(enters.x, enters.y), enters.z), 0);
    float leave = min(min(min(leaves.x, leaves.y), leaves.z), far);
    return enter <= leave ? enter : out_of_reach;
}

/// The nearest triangle of the map, if it is nearer than what was hit before.
void traceMap(float3 from, float3 direction, inout Hit hit) {
    static const int most_waiting = 24;

    float3 inverse = 1 / select(abs(direction) < 1e-7, 1e-7, direction);
    uint waiting[most_waiting] = {};
    int waiting_count = 0;
    uint current = 0;
    if (distanceToNode(frame.nodes[0], from, inverse, hit.far) > nearly_out_of_reach) return;

    while (true) {
        Node node = frame.nodes[current];
        if (node.count > 0) {
            for (uint i = node.first; i < node.first + node.count; i++) {
                // Möller and Trumbore's way to hit a triangle.
                Triangle triangle = frame.triangles[i];
                float3 across_v = cross(direction, triangle.v);
                float3 from_corner = from - triangle.corner;
                float3 across_u = cross(from_corner, triangle.u);
                float determinant = dot(triangle.u, across_v);
                if (abs(determinant) < 1e-9) continue;

                float along_u = dot(from_corner, across_v) / determinant;
                float along_v = dot(direction, across_u) / determinant;
                float far = dot(triangle.v, across_u) / determinant;
                if (along_u < 0 || along_v < 0 || along_u + along_v > 1 || far < 1e-4 || far >= hit.far) continue;

                hit.far = far;
                hit.normal = normalize(cross(triangle.u, triangle.v));
                hit.color = dot(hit.normal, direction) > 0 ? back_side : map_mark | triangle.material;
            }
        } else {
            uint left = node.first;
            uint right = node.first + 1;
            float to_left = distanceToNode(frame.nodes[left], from, inverse, hit.far);
            float to_right = distanceToNode(frame.nodes[right], from, inverse, hit.far);
            uint nearer = to_left <= to_right ? left : right;
            uint other = to_left <= to_right ? right : left;

            if (max(to_left, to_right) < nearly_out_of_reach && waiting_count < most_waiting) waiting[waiting_count++] = other;
            if (min(to_left, to_right) < nearly_out_of_reach) {
                current = nearer;
                continue;
            }
        }

        if (waiting_count == 0) return;
        current = waiting[--waiting_count];
    }
}

/// The kind of block in a cell. Four of them share one number.
uint cellAt(int3 cell) {
    if (any(cell < 0) || any(cell >= frame.size)) return 0;
    uint index = uint(cell.y + frame.size.y * (cell.x + frame.size.x * cell.z));
    return frame.cells[index >> 2] >> (8 * (index & 3)) & 255;
}

/// Where cell 0, 0, 0 of the world of blocks begins.
float3 landCorner() {
    return float3(-frame.size.x / 2, 0, -frame.size.z / 2);
}

/// Goes from block to block until one stops the light. Water and glass let it through, lamps do not.
void traceLand(float3 from, float3 direction, inout Hit hit) {
    static const int most_steps = 400;

    direction = select(abs(direction) < 1e-6, 1e-6, direction);
    float3 start = from - landCorner();
    float3 inverse = 1 / direction;

    // Start where the ray enters the world.
    float3 to_low = -start * inverse;
    float3 to_high = (float3(frame.size) - start) * inverse;
    float3 enters = min(to_low, to_high);
    float3 leaves = max(to_low, to_high);
    float far = max(max(max(enters.x, enters.y), enters.z), 0);
    float leave = min(min(min(leaves.x, leaves.y), leaves.z), hit.far);
    if (far >= leave) return;

    int3 cell = clamp(int3(floor(start + direction * (far + 1e-4))), 0, frame.size - 1);
    int3 step = int3(sign(direction));
    // How far the ray goes to cross one cell, and to reach the next one, along x, y and z.
    float3 per_cell = abs(inverse);
    float3 next = (float3(cell) + select(direction > 0, 1.0, 0.0) - start) * inverse;
    float3 axis = enters.x >= far && far > 0 ? float3(1, 0, 0) : enters.y >= far && far > 0 ? float3(0, 1, 0) : float3(0, 0, 1);

    for (int i = 0; i < most_steps; i++) {
        uint which = cellAt(cell);
        if (which != 0) {
            Kind kind = frame.kinds[which];
            if (kind.surface < glass || kind.glow > 0) {
                hit.far = far;
                hit.normal = -axis * float3(step);
                hit.color = block_mark | which;
                return;
            }
        }

        if (next.x < next.y && next.x < next.z) {
            far = next.x;
            next.x += per_cell.x;
            cell.x += step.x;
            axis = float3(1, 0, 0);
        } else if (next.y < next.z) {
            far = next.y;
            next.y += per_cell.y;
            cell.y += step.y;
            axis = float3(0, 1, 0);
        } else {
            far = next.z;
            next.z += per_cell.z;
            cell.z += step.z;
            axis = float3(0, 0, 1);
        }
        if (far >= leave) return;
    }
}

/// The nearest box along a ray. Few enough boxes to simply try all of them, on any GPU.
void traceBoxes(float3 from, float3 direction, uint box_count, inout Hit hit) {
    for (uint i = 0; i < box_count; i++) {
        Box box = frame.boxes[i];
        float3 start = from - box.center;
        float3 way = direction;
        bool turned = box.yaw != 0 || box.pitch != 0;
        if (turned) {
            start = fromWorldToBox(box, start);
            way = fromWorldToBox(box, way);
        }
        way = select(abs(way) < 1e-6, 1e-6, way);

        float3 middle = -start / way;
        float3 half_way = abs(box.size * 0.5 / way);
        float3 enters = middle - half_way;
        float3 leaves = middle + half_way;
        float enter = max(max(enters.x, enters.y), enters.z);
        float leave = min(min(leaves.x, leaves.y), leaves.z);
        if (enter > leave || leave < 0 || max(enter, 0) >= hit.far) continue;

        hit.far = max(enter, 0);
        float3 axis = enters.x == enter ? float3(1, 0, 0) : enters.y == enter ? float3(0, 1, 0) : float3(0, 0, 1);
        hit.normal = turned ? fromBoxToWorld(box, axis * -sign(way)) : axis * -sign(way);
        hit.color = box.color;
    }
}

/// The nearest thing along a ray: one of the first `box_count` boxes, the map or a block.
Hit trace(float3 from, float3 direction, float reach, uint box_count) {
    Hit hit = nothingWithin(reach);
    traceBoxes(from, direction, box_count, hit);
    if (frame.nodes != nullptr) traceMap(from, direction, hit);
    if (frame.cells != nullptr) traceLand(from, direction, hit);
    return hit;
}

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

static const float probe_ray_reach = 200;

/// What a ray from a probe brings back.
float3 lightAlong(float3 from, float3 direction, Hit hit) {
    float3 light;
    if (hit.far >= probe_ray_reach) light = min(sky(direction), 4);
    else {
        float3 position = from + direction * hit.far + hit.normal * 0.01;
        float sun = saturate(dot(hit.normal, frame.sun_direction));
        if (sun > 0 && trace(position, frame.sun_direction, probe_ray_reach, frame.traced).far < probe_ray_reach) sun = 0;
        // Last time's probes light what we hit, so light keeps bouncing.
        light = paint(hit.color) * (frame.sun_light * sun + lamplight(position, hit.normal) + bounced(position, hit.normal));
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

[shader("compute")] [numthreads(16, 1, 1)]
void updateProbes(uint3 id : SV_DispatchThreadID) {
    uint probe_count = frame.grid.x * frame.grid.y * frame.grid.z;
    if (id.x >= min(frame.updates, probe_count)) return;

    uint which = (frame.first + id.x) % probe_count;
    int3 cell = int3(which % frame.grid.x, which / frame.grid.x % frame.grid.y, which / (frame.grid.x * frame.grid.y));
    cell = frame.window + wrapped(cell - frame.window);
    float3 from = frame.corner + cell * frame.spacing;

    // On a weak GPU one long row of rays holds up the whole picture, so it takes fewer and needs more time to settle.
    uint ray_count = frame.strong != 0 ? 48u : 24u;
    // The same even spread of directions, turned a different way every time.
    float first_angle = 6.283 * hash(float3(which % 977, frame.tick % 1009, 1));
    float first_height = hash(float3(which % 983, frame.tick % 1013, 2));

    // Light in rgb and distance in w, as in Probe.
    float4 all = 0;
    float4 along_x = 0;
    float4 along_y = 0;
    float4 along_z = 0;
    uint back_sides = 0;
    for (uint i = 0; i < ray_count; i++) {
        float height = 1 - 2 * frac((i + 0.5) / ray_count + first_height);
        // Turning by the golden angle never repeats a direction.
        float angle = first_angle + i * 2.39996323;
        float radius = sqrt(1 - height * height);
        float3 direction = float3(cos(angle) * radius, height, sin(angle) * radius);

        Hit hit = trace(from, direction, probe_ray_reach, frame.traced);
        if (hit.far == 0) {
            // Inside something solid. Without a count nobody uses it.
            frame.probes[which].count = 0;
            frame.probes[which].tag = probeTag(cell);
            return;
        }
        if (hit.color == back_side) back_sides++;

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
