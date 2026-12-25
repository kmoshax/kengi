// Plants, as rays see them: a box of leaves over every square. That is enough for light, which is spread over metres.
__exported import hit;
__exported import plants.layout;

/// Only for a world that has plants.
Plants readPlants() {
    return *(Plants*)frame.pieces[plants_place];
}

/// The crowns over a square together.
struct Roof {
    /// Heights in the world.
    float low;
    float high;
    /// How much light a metre takes away, as a power of e. 0 is open sky.
    float dense;
    uint kind;
};

/// packing.zig does the same.
uint packedRoof(Roof roof) {
    if (roof.dense == 0) return 0;
    uint low = uint(clamp((roof.low + 1024) * 16, 0, 65535));
    uint metres = uint(clamp(round((roof.high - roof.low) * 4), 1, 255));
    uint dense = uint(clamp(round(sqrt(roof.dense / 2) * 15), 1, 15));
    return low | metres << 16 | dense << 24 | roof.kind << 28;
}

Roof roofAt(Plants plants, int2 at) {
    int2 in_world = at + int(plants.roofs_side / 2);
    if (any(in_world < 0) || any(in_world >= int(plants.roofs_side))) return {};
    uint packed = plants.roofs[in_world.y * plants.roofs_side + in_world.x];
    float low = (packed & 65535) / 16.0 - 1024;
    float dense = (packed >> 24 & 15) / 15.0;
    return { low, low + (packed >> 16 & 255) / 4.0, 2 * dense * dense, packed >> 28 };
}

/// Goes from square to square, until so many leaves are in the way that little light would come through.
void tracePlants(Ray ray, inout Hit hit) {
    static const int most_steps = 80;
    static const float closed = 1.2;
    if (ray.only_changing || ray.only_exact) return;

    Plants plants = readPlants();
    float3 way = select(abs(ray.direction) < 1e-6, 1e-6, ray.direction);
    float2 ahead = select(way.xz > 0, 1.0, 0.0);

    // Nothing grows outside of the squares, or below and above all crowns.
    float size = plants.roof_size;
    float edge = plants.roofs_side * size * 0.5;
    float2 to_sides = -ray.from.xz / way.xz;
    float2 to_edges = edge / abs(way.xz);
    float2 to_crowns = (float2(plants.roofs_from, plants.roofs_to) - ray.from.y) / way.y;
    float begins = max(max(0, min(to_crowns.x, to_crowns.y)), max(to_sides.x - to_edges.x, to_sides.y - to_edges.y));
    float last = min(min(hit.far, max(to_crowns.x, to_crowns.y)), min(to_sides.x + to_edges.x, to_sides.y + to_edges.y));

    // A ray that begins between leaves gets out.
    float passed = 0;
    for (int i = 0; i < most_steps && begins < last; i++) {
        static const float little = 2e-3;
        int2 at = int2(floor((ray.from.xz + way.xz * (begins + little)) / size));
        float2 to_end = ((at + ahead) * size - ray.from.xz) / way.xz;
        float ends = max(min(min(to_end.x, to_end.y), last), begins + little);

        Roof roof = roofAt(plants, at);
        if (roof.dense > 0) {
            float2 crossings = (float2(roof.low, roof.high) - ray.from.y) / way.y;
            float enters = max(begins, min(crossings.x, crossings.y));
            float leaves = min(ends, max(crossings.x, crossings.y));
            if (enters < leaves) {
                float more = (leaves - enters) * roof.dense;
                if (passed + more > closed && (i > 0 || enters > 0)) {
                    // Leaves turn to every side, and more of them to the light above.
                    float3 normal = normalize(float3(0, 1, 0) - ray.direction * 0.8);
                    float3 color = plants.kinds[roof.kind].leaf_color;
                    hit = { enters + (closed - passed) / roof.dense, normal, color, false };
                    return;
                }
                passed += more;
            }
        }
        begins = ends;
    }
}
