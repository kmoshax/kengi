// The triangles of a map, as rays see them. They are found through boxes in boxes.
__exported import hit;
__exported import map.layout;

/// Only for a world that has a map.
Map readMap() {
    return *(Map*)frame.pieces[map_place];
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
void traceMap(Ray ray, inout Hit hit) {
    if (ray.only_changing) return;

    static const int most_waiting = 24;
    static const uint no_material = 0xffffffffu;

    Map map = readMap();
    float3 from = ray.from;
    float3 direction = ray.direction;
    float3 inverse = 1 / select(abs(direction) < 1e-7, 1e-7, direction);
    uint waiting[most_waiting] = {};
    int waiting_count = 0;
    uint current = 0;
    float nearest = hit.far;
    float3 normal = 0;
    uint material = no_material;
    if (distanceToNode(map.nodes[0], from, inverse, nearest) > nearly_out_of_reach) return;

    while (true) {
        Node node = map.nodes[current];
        if (node.count > 0) {
            for (uint i = node.first; i < node.first + node.count; i++) {
                // Möller and Trumbore's way to hit a triangle.
                Triangle triangle = map.triangles[i];
                float3 across_v = cross(direction, triangle.v);
                float3 from_corner = from - triangle.corner;
                float3 across_u = cross(from_corner, triangle.u);
                float determinant = dot(triangle.u, across_v);
                if (abs(determinant) < 1e-9) continue;

                float along_u = dot(from_corner, across_v) / determinant;
                float along_v = dot(direction, across_u) / determinant;
                float far = dot(triangle.v, across_u) / determinant;
                if (along_u < 0 || along_v < 0 || along_u + along_v > 1 || far < 1e-4 || far >= nearest) continue;

                nearest = far;
                normal = cross(triangle.u, triangle.v);
                material = triangle.material;
            }
        } else {
            uint left = node.first;
            uint right = node.first + 1;
            float to_left = distanceToNode(map.nodes[left], from, inverse, nearest);
            float to_right = distanceToNode(map.nodes[right], from, inverse, nearest);
            uint nearer = to_left <= to_right ? left : right;
            uint other = to_left <= to_right ? right : left;

            if (max(to_left, to_right) < nearly_out_of_reach && waiting_count < most_waiting) waiting[waiting_count++] = other;
            if (min(to_left, to_right) < nearly_out_of_reach) {
                current = nearer;
                continue;
            }
        }

        bool is_enough = ray.any && material != no_material;
        if (is_enough || waiting_count == 0) break;
        current = waiting[--waiting_count];
    }
    if (material == no_material) return;

    bool is_back = dot(normal, direction) > 0;
    float3 color = is_back ? 0 : map.materials[material].tint * 0.85;
    hit = { nearest, normalize(normal), color, is_back };
}

/// A map has no places below the water that stay dry.
bool isDryInMap(float3 place) {
    return false;
}
