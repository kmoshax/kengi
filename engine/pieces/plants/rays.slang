// Plants, as rays see them: a box of leaves over every square. That is enough for light, which is spread over metres.
__exported import hit;
__exported import plants.layout;

/// Only for a world that has plants.
Plants readPlants() {
    return *(Plants*)frame.pieces[plants_place];
}

/// The crowns over a square together, in metres above its ground.
struct Roof {
    float low;
    float high;
    /// How much light a metre takes away, as a power of e. 0 is open sky.
    float dense;
    uint kind;
};

uint packedRoof(Roof roof) {
    uint3 parts = uint3(saturate(float3(roof.low / 64, roof.high / 64, roof.dense / 2)) * 255 + 0.5);
    return parts.x | parts.y << 8 | parts.z << 16 | roof.kind << 24;
}

Roof roofAt(Plants plants, int2 at) {
    int2 in_world = at + int(plants.side / 2);
    if (any(in_world < 0) || any(in_world >= int(plants.side))) return {};
    uint packed = plants.roofs[in_world.y * plants.side + in_world.x];
    return { (packed & 255) * 64 / 255.0, (packed >> 8 & 255) * 64 / 255.0, (packed >> 16 & 255) * 2 / 255.0, packed >> 24 };
}

float heightNear(float2 place) {
    int side = int(frame.heights_side);
    int2 at = clamp(int2(round(place / heights_apart)) + side / 2, 0, side - 1);
    return frame.heights[at.y * side + at.x];
}

/// Goes from square to square, until so many leaves are in the way that little light would come through.
void tracePlants(Ray ray, inout Hit hit) {
    static const int most_steps = 80;
    static const float closed = 1.2;
    if (ray.only_changing || ray.only_exact) return;

    Plants plants = readPlants();
    float3 way = select(abs(ray.direction) < 1e-6, 1e-6, ray.direction);
    float2 ahead = select(way.xz > 0, 1.0, 0.0);
    // A ray that begins between leaves gets out.
    float begins = 0;
    float passed = 0;
    for (int i = 0; i < most_steps && begins < hit.far; i++) {
        static const float little = 2e-3;
        int2 at = int2(floor((ray.from.xz + way.xz * (begins + little)) / square));
        float2 to_end = ((at + ahead) * square - ray.from.xz) / way.xz;
        float ends = max(min(min(to_end.x, to_end.y), hit.far), begins + little);

        Roof roof = roofAt(plants, at);
        if (roof.dense > 0) {
            float ground = heightNear((at + 0.5) * square);
            float2 crossings = (ground + float2(roof.low, roof.high) - ray.from.y) / way.y;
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
