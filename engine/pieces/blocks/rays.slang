// A world of blocks, as rays see it.
__exported import hit;
__exported import blocks.layout;
import scans;

/// Only for a world that has blocks. Read it once, because every step through memory costs time.
Land readLand() {
    return *(Land*)frame.pieces[blocks_place];
}

/// The kind of block in a cell. Four of them share one number.
uint cellAt(Land land, int3 cell) {
    if (any(cell < 0) || any(cell >= land.size)) return 0;
    uint index = uint(cell.y + land.size.y * (cell.x + land.size.x * cell.z));
    return land.cells[index >> 2] >> (8 * (index & 3)) & 255;
}

/// Where cell 0, 0, 0 of the world of blocks begins.
float3 landCorner(Land land) {
    return float3(-land.size.x / 2, 0, -land.size.z / 2);
}

/// Goes from block to block until one stops the light. Water and glass let it through, lamps do not.
void traceBlocks(Ray ray, inout Hit hit) {
    static const int most_steps = 400;

    Land land = readLand();
    float3 direction = select(abs(ray.direction) < 1e-6, 1e-6, ray.direction);
    float3 start = ray.from - landCorner(land);
    float3 inverse = 1 / direction;

    // Start where the ray enters the world.
    float3 to_low = -start * inverse;
    float3 to_high = (float3(land.size) - start) * inverse;
    float3 enters = min(to_low, to_high);
    float3 leaves = max(to_low, to_high);
    float far = max(max(max(enters.x, enters.y), enters.z), 0);
    float leave = min(min(min(leaves.x, leaves.y), leaves.z), hit.far);
    if (far >= leave) return;

    int3 cell = clamp(int3(floor(start + direction * (far + 1e-4))), 0, land.size - 1);
    int3 step = int3(sign(direction));
    // How far the ray goes to cross one cell, and to reach the next one, along x, y and z.
    float3 per_cell = abs(inverse);
    float3 next = (float3(cell) + select(direction > 0, 1.0, 0.0) - start) * inverse;
    float3 axis = enters.x >= far && far > 0 ? float3(1, 0, 0) : enters.y >= far && far > 0 ? float3(0, 1, 0) : float3(0, 0, 1);

    for (int i = 0; i < most_steps; i++) {
        uint which = cellAt(land, cell);
        if (which != 0) {
            Kind kind = land.kinds[which];
            if (!isClear(kind.surface) || kind.glow > 0) {
                Material material = { kind.color, kind.surface };
                hit = { far, -axis * float3(step), plainColor(material), false };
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

/// Water stays out of blocks of air.
bool isDryInBlocks(float3 place) {
    Land land = readLand();
    int3 cell = int3(floor(place - landCorner(land)));
    bool is_inside = all(cell >= 0) && all(cell < land.size);
    return is_inside && cellAt(land, cell) == 0;
}
