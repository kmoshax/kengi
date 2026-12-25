// Tells every cell around the eye which lamps reach into it.
import lamp_cells;

[shader("compute")] [numthreads(64, 1, 1)]
void forgetLamps(uint3 id : SV_DispatchThreadID) {
    if (id.x < lamp_cells) frame.lamp_lists[id.x] = 0;
    if (id.x == lamp_cells) frame.lamp_lists[id.x] = 1;
}

/// Whether any of its light falls into a cell.
bool reachesCell(Lamp lamp, float3 low, float size) {
    float3 outside = max(max(low - lamp.position, lamp.position - low - size), 0);
    if (dot(outside, outside) >= lamp.reach * lamp.reach) return false;
    if (lamp.narrow <= -1) return true;

    // The cell as a ball: so far to the side its middle may be.
    float radius = size * 0.866;
    float3 way = low + size * 0.5 - lamp.position;
    float far = length(way);
    if (far <= radius) return true;
    return acos(clamp(dot(way / far, lamp.ahead), -1, 1)) - asin(radius / far) < acos(lamp.narrow);
}

void addLamp(uint lamp, uint list) {
    uint place;
    InterlockedAdd(frame.lamp_lists[lamp_cells], 1, place);
    if (place >= lamp_nodes) {
        if (frame.broken != nullptr) InterlockedAdd(frame.broken.lost_lamps, 1);
        return;
    }

    uint next;
    InterlockedExchange(frame.lamp_lists[list], place, next);
    frame.lamp_nodes[place] = { lamp, next };
}

/// One lamp and one size of cells for each group. Its threads share the cells around the lamp.
[shader("compute")] [numthreads(64, 1, 1)]
void sortLamps(uint3 group : SV_GroupID, uint thread : SV_GroupIndex) {
    Lamp lamp = frame.lamps[group.x];
    float size = lampCellSize(group.y);
    int3 begin = firstLampCell(group.y);
    int3 first = max(int3(floor((lamp.position - lamp.reach) / size)) - begin, 0);
    int3 last = min(int3(floor((lamp.position + lamp.reach) / size)) - begin, int3(lamp_cells_wide, lamp_cells_high, lamp_cells_wide) - 1);
    if (any(last < first)) return;

    uint3 count = last - first + 1;
    for (uint i = thread; i < count.x * count.y * count.z; i += 64) {
        int3 cell = first + int3(i % count.x, i / count.x % count.y, i / (count.x * count.y));
        if (reachesCell(lamp, (begin + cell) * size, size)) addLamp(group.x, lampListOf(group.y, cell));
    }
}
