// A world of blocks, as rays see it.
__exported import hit;
__exported import blocks.layout;
import scans;

/// Only for a world that has blocks. Read it once, because every step through memory costs time.
Land readLand() {
    return *(Land*)frame.pieces[blocks_place];
}

/// What `Land.places` says about a place. It knows only a square around the eye, which is larger on each further level.
uint readPlaces(Land land, int2 place, int level) {
    int2 number = place >> (5 + level);
    int2 middle = int2(floor(frame.eye.xz)) >> (5 + level);
    if (any(abs(number - middle) >= places_wide / 2)) return no_part;
    number &= places_wide - 1;
    return land.places[number.x + places_wide * (number.y + places_wide * level)];
}

/// The part that is drawn at a place, or `no_part`. It looks at `level` first, and leaves there where it found the part.
uint partAt(Land land, int2 place, inout int level) {
    for (uint i = 0; i < 2 * land.level_count; i++) {
        uint found = readPlaces(land, place, level);
        if (found < finer_parts) return found;
        level += found == finer_parts ? -1 : 1;
        if (level == int(land.level_count)) break;
    }
    return no_part;
}

/// Which of the runs in `Land.columns` belong to one column. They follow the starts of all columns.
struct Column {
    uint first_run;
    uint begin;
    uint end;
    int top;
};

static const uint columns_in_part = 32 * 32;

Column columnOf(Land land, Part part, int2 column) {
    uint number = part.columns + column.x + 32 * column.y;
    uint here = land.columns[number];
    uint next = land.columns[number + 1];
    uint start_mask = (1u << column_start_bits) - 1;
    return { part.columns + columns_in_part + 1, here & start_mask, next & start_mask, int(here >> column_start_bits) };
}

/// The kind in the lower 8 bits, and then the highest block.
uint runAt(Land land, Column column, uint run) {
    uint pair = land.columns[column.first_run + (run >> 1)];
    return (run & 1) == 0 ? pair & 0xffff : pair >> 16;
}

/// The run that a height is in, or `end` for the open sky.
uint runWith(Land land, Column column, int y) {
    if (y >= column.top) return column.end;
    uint run = column.begin;
    while (run < column.end && int(runAt(land, column, run) >> 8) < y) run++;
    return run;
}

/// The kind of block at a place in a part. Far away it is that of a wide column.
uint cellIn(Land land, Part part, int3 cell) {
    Column column = columnOf(land, part, (cell.xz - part.corner) >> part.level);
    uint run = runWith(land, column, cell.y);
    return run == column.end ? 0 : runAt(land, column, run) & 255;
}

Cover coverAt(Land land, Part part, int2 column) {
    return land.covers[part.covers + column.x + 32 * column.y];
}

/// The mean of what lies on top at four places in a far column.
float3 colorFromAbove(Land land, Cover cover) {
    float3 sum = 0;
    for (uint i = 0; i < 4; i++) {
        Kind kind = land.kinds[cover.tops >> 8 * i & 255];
        Material material = { kind.color, kind.surface };
        sum += plainColor(material);
    }
    return sum / 4;
}

/// What a ray sees of a block in a column. Far away only steep places show what is below the top.
float3 colorInColumn(Land land, Part part, int2 column, int top, float height, Kind kind) {
    bool is_covered = part.level > 0 && height >= top - (1 << part.level);
    if (is_covered) return colorFromAbove(land, coverAt(land, part, column));
    Material material = { kind.color, kind.surface };
    return plainColor(material);
}

/// Water and glass let light through, lamps do not.
bool stopsLight(Kind kind) {
    return !isClear(kind.surface) || kind.glow > 0;
}

/// Goes up or down in one column, from one run to the next. `far` is where the ray comes in, `normal` the side it comes through.
bool traceColumn(Land land, Part part, int2 cell, Column column, float height, float speed, float far, float leave, float3 normal, inout Hit hit) {
    uint run = runWith(land, column, max(int(floor(height + speed * far)), 0));
    while (true) {
        uint bits = run == column.end ? 0 : runAt(land, column, run);
        if ((bits & 255) != 0) {
            Kind kind = land.kinds[bits & 255];
            if (stopsLight(kind)) {
                hit = { far, normal, colorInColumn(land, part, cell, column.top, height + speed * far, kind), false };
                return true;
            }
        }

        bool is_last = speed > 0 ? run == column.end : run == column.begin;
        if (is_last) return false;
        int border = speed > 0 ? int(bits >> 8) + 1 : int(runAt(land, column, run - 1) >> 8) + 1;
        far = max(far, (border - height) / speed);
        if (far >= leave) return false;
        run += speed > 0 ? 1 : -1;
        normal = float3(0, -sign(speed), 0);
    }
}

/// Goes from column to column until a block stops the light, and over whole parts where the ray is above all that is in them.
void traceBlocks(Ray ray, inout Hit hit) {
    static const int most_steps = 400;

    Land land = readLand();
    float3 direction = select(abs(ray.direction) < 1e-6, 1e-6, ray.direction);
    float3 inverse = 1 / direction;
    bool2 goes_up = direction.xz > 0;

    // Start where the ray comes down into the world.
    float to_floor = -ray.from.y * inverse.y;
    float to_ceiling = (land.height - ray.from.y) * inverse.y;
    float far = max(min(to_floor, to_ceiling), 0);
    float leave = min(max(to_floor, to_ceiling), hit.far);
    float3 normal = far > 0 ? float3(0, -sign(direction.y), 0) : float3(-sign(direction.x), 0, 0);

    int2 block = int2(floor(ray.from.xz + direction.xz * far));
    int level = 0;
    Part part = {};
    bool knows_part = false;

    for (int i = 0; i < most_steps && far < leave; i++) {
        bool is_inside = knows_part && all(((block - part.corner) >> (5 + level)) == 0);
        if (!is_inside) {
            uint number = partAt(land, block, level);
            if (number == no_part) return;
            part = land.parts[number];
            knows_part = true;
        }

        // The ray leaves the part above everything, or at least this column.
        int2 part_border = part.corner + select(goes_up, 32 << level, 0);
        float2 to_part_border = (float2(part_border) - ray.from.xz) * inverse.xz;
        float leaves_part = min(min(to_part_border.x, to_part_border.y), leave);
        float lowest = ray.from.y + direction.y * (direction.y > 0 ? far : leaves_part);
        bool is_above = lowest >= part.top;

        int cell_level = is_above ? 5 + level : level;
        int2 cell = (block - part.corner) >> cell_level;
        int2 low = part.corner + (cell << cell_level);
        int2 border = low + select(goes_up, 1 << cell_level, 0);
        float2 to_border = (float2(border) - ray.from.xz) * inverse.xz;
        int axis = to_border.x < to_border.y ? 0 : 1;
        float next = max(to_border[axis], far);

        if (!is_above) {
            Column column = columnOf(land, part, cell);
            float lowest_here = ray.from.y + direction.y * (direction.y > 0 ? far : min(next, leave));
            bool may_hit = lowest_here < column.top;
            if (may_hit && traceColumn(land, part, cell, column, ray.from.y, direction.y, far, min(next, leave), normal, hit)) return;
        }

        far = next;
        normal = axis == 0 ? float3(-sign(direction.x), 0, 0) : float3(0, 0, -sign(direction.z));
        // Whole numbers on the way across, so that the ray never stays in the same column.
        int2 beside = int2(floor(ray.from.xz + direction.xz * far));
        block = clamp(beside, low, low + (1 << cell_level) - 1);
        block[axis] = goes_up[axis] ? border[axis] : border[axis] - 1;
    }
}

/// Below the water there are caves, and holes that somebody dug. Only whole blocks tell where water is.
bool isDryInBlocks(float3 place) {
    Land land = readLand();
    int3 cell = int3(floor(place));
    int level = 0;
    uint number = partAt(land, cell.xz, level);
    return number != no_part && level == 0 && cellIn(land, land.parts[number], cell) == 0;
}
