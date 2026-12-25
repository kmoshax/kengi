// A world of blocks, as rays see it.
__exported import rays;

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
