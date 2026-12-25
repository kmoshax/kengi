// Hills, as rays see them: straight between their points.
__exported import hit;
__exported import hills.layout;
import heights;
import scans;

/// Only for a world that has hills.
Hills readHills() {
    return *(Hills*)frame.pieces[hills_place];
}

/// Of the point `at`, and of the three after it.
float4 heightsAround(int2 at) {
    int side = int(frame.heights_side);
    int2 low = clamp(at, 0, side - 1);
    int2 high = clamp(at + 1, 0, side - 1);
    return float4(frame.heights[low.y * side + low.x], frame.heights[low.y * side + high.x], frame.heights[high.y * side + low.x], frame.heights[high.y * side + high.x]);
}

float heightWithin(float4 heights, float2 part) {
    return lerp(lerp(heights.x, heights.y, part.x), lerp(heights.z, heights.w, part.x), part.y);
}

float3 plainSoil(Material soil) {
    return soil.kind == grass && frame.blades_end > 0 ? frame.grass : plainColor(soil);
}

/// The colour of all soils at one point together.
float3 soilColor(Hills hills, int2 at) {
    int side = int(frame.heights_side);
    at = clamp(at, 0, side - 1);
    uint cover = hills.covers[at.y * side + at.x];
    float3 color = plainSoil(hills.soils[0]);
    for (int i = 1; i < most_soils; i++) color = lerp(color, plainSoil(hills.soils[i]), (cover >> (8 * (i - 1)) & 255) / 255.0);
    return color;
}

/// Goes from tile to tile, and through the cells of those that it does not pass over.
void traceHills(Ray ray, inout Hit hit) {
    if (ray.only_changing || ray.only_exact) return;

    static const int most_steps = 160;
    /// The ground is drawn round where this goes straight, so nothing on it begins more than this below.
    static const float slack = 0.5;

    Hills hills = readHills();
    int side = int(frame.heights_side);
    int tiles = side / tile_points;
    float3 direction = select(abs(ray.direction) < 1e-6, 1e-6, ray.direction);
    // Counted in points along x and z.
    float3 from = float3(ray.from.x / heights_apart + side / 2, ray.from.y, ray.from.z / heights_apart + side / 2);
    float3 way = float3(direction.x / heights_apart, direction.y, direction.z / heights_apart);
    if (any(from.xz < 0) || any(from.xz >= side - 1)) return;

    int2 first = int2(floor(from.xz));
    float below = heightWithin(heightsAround(first), from.xz - first) - from.y;
    if (below > slack) {
        hit = { 0, float3(0, 1, 0), float3(0), false };
        return;
    }
    from.y += max(below, 0) + 0.01;

    float2 inverse = 1 / way.xz;
    float2 ahead = select(way.xz > 0, 1.0, 0.0);
    float far = 0;
    for (int i = 0; i < most_steps; i++) {
        // Surely past the last border.
        static const float little = 2e-3;
        float2 place = from.xz + way.xz * (far + little);
        if (any(place < 0) || any(place >= side - 1)) return;

        int2 tile = int2(place) / tile_points;
        float2 to_tile_end = ((tile + ahead) * tile_points - from.xz) * inverse;
        float tile_end = min(min(to_tile_end.x, to_tile_end.y), hit.far);
        float lowest = from.y + way.y * (way.y < 0 ? tile_end : far);
        if (lowest > hills.tops[tile.y * tiles + tile.x]) {
            far = max(tile_end, far + little);
        } else {
            int2 cell = int2(place);
            float2 to_end = (cell + ahead - from.xz) * inverse;
            float end = min(min(to_end.x, to_end.y), hit.far);
            float4 heights = heightsAround(cell);
            float above_first = from.y + way.y * far - heightWithin(heights, saturate(from.xz + way.xz * far - cell));
            float above_last = from.y + way.y * end - heightWithin(heights, saturate(from.xz + way.xz * end - cell));
            if (above_last < 0) {
                hit.far = lerp(far, end, saturate(above_first / max(above_first - above_last, 1e-6)));
                float2 slope = float2(heights.y - heights.x + heights.w - heights.z, heights.z - heights.x + heights.w - heights.y) * 0.5 / heights_apart;
                hit.normal = groundNormal(slope);
                hit.color = ray.any ? float3(0) : soilColor(hills, cell);
                hit.is_back = false;
                return;
            }
            far = max(end, far + little);
        }
        if (far >= hit.far) return;
    }
}
