// The triangles of a map, as rays see them. They are found through boxes in boxes.
__exported import hit;
__exported import map.layout;
import scans;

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

/// What a node leads to: its triangles, or the first of its two children. In one number, so whoever goes there need not read the node again.
struct Way {
    uint packed = 0;

    __init(Node node) {
        packed = node.first << count_bits | node.count;
    }

    uint first() {
        return packed >> count_bits;
    }

    /// 0 when it leads to children.
    uint triangleCount() {
        return packed & (1 << count_bits) - 1;
    }
};

struct TriangleHit {
    float far;
    /// Of the triangle, when there is one.
    uint number = no_triangle;

    static const uint no_triangle = 0xffffffffu;
};

/// Möller and Trumbore's way to hit a triangle.
void meetTriangle(Triangle triangle, uint number, float3 from, float3 direction, inout TriangleHit nearest) {
    float3 across_v = cross(direction, triangle.v);
    float3 from_corner = from - triangle.corner;
    float3 across_u = cross(from_corner, triangle.u);
    float determinant = dot(triangle.u, across_v);
    if (abs(determinant) < 1e-9) return;

    float along_u = dot(from_corner, across_v) / determinant;
    float along_v = dot(direction, across_u) / determinant;
    float far = dot(triangle.v, across_u) / determinant;
    bool is_inside = along_u >= 0 && along_v >= 0 && along_u + along_v <= 1;
    if (is_inside && far >= 1e-4 && far < nearest.far) nearest = { far, number };
}

/// The nearest triangle before `far`, or with `any` the first one that is found.
TriangleHit meetTriangles(Map map, float3 from, float3 direction, float far, bool any) {
    static const int most_waiting = 24;

    TriangleHit nearest = { far };
    float3 inverse = 1 / select(abs(direction) < 1e-7, 1e-7, direction);
    Node root = map.nodes[0];
    if (distanceToNode(root, from, inverse, far) > nearly_out_of_reach) return nearest;

    Way waiting[most_waiting] = {};
    int waiting_count = 0;
    Way current = Way(root);
    while (true) {
        uint count = current.triangleCount();
        if (count == 0) {
            Node left = map.nodes[current.first()];
            Node right = map.nodes[current.first() + 1];
            float to_left = distanceToNode(left, from, inverse, nearest.far);
            float to_right = distanceToNode(right, from, inverse, nearest.far);
            bool left_first = to_left <= to_right;

            if (max(to_left, to_right) < nearly_out_of_reach && waiting_count < most_waiting) {
                waiting[waiting_count++] = Way(left_first ? right : left);
            }
            if (min(to_left, to_right) < nearly_out_of_reach) {
                current = Way(left_first ? left : right);
                continue;
            }
        }
        for (uint i = 0; i < count; i++) {
            uint number = current.first() + i;
            meetTriangle(map.triangles[number], number, from, direction, nearest);
        }

        bool is_enough = any && nearest.number != TriangleHit.no_triangle;
        if (is_enough || waiting_count == 0) return nearest;
        current = waiting[--waiting_count];
    }
}

/// What the colours of a triangle are multiplied with.
float3 dyeOf(Triangle triangle) {
    return float3(triangle.dye & 1023, triangle.dye >> 10 & 1023, triangle.dye >> 20) * (brightest_dye / 1023);
}

/// The nearest triangle of the map, if it is nearer than what was hit before.
void traceMap(Ray ray, inout Hit hit) {
    if (ray.only_changing) return;

    Map map = readMap();
    TriangleHit nearest = meetTriangles(map, ray.from, ray.direction, hit.far, ray.any);
    if (nearest.number == TriangleHit.no_triangle) return;

    Triangle triangle = map.triangles[nearest.number];
    float3 normal = normalize(cross(triangle.u, triangle.v));
    bool is_back = dot(normal, ray.direction) > 0;
    float3 color = is_back || ray.any ? 0 : min(plainColor(map.materials[triangle.material]) * dyeOf(triangle), 0.95);
    hit = { nearest.far, normal, color, is_back };
}
