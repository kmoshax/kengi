// Plain boxes, as rays see them.
__exported import hit;

float3 turn(float3 vector, float yaw) {
    float sine = sin(yaw);
    float cosine = cos(yaw);
    return float3(cosine * vector.x + sine * vector.z, vector.y, -sine * vector.x + cosine * vector.z);
}

float3 tilt(float3 vector, float pitch) {
    float sine = sin(pitch);
    float cosine = cos(pitch);
    return float3(vector.x, cosine * vector.y - sine * vector.z, sine * vector.y + cosine * vector.z);
}

float3 lean(float3 vector, float roll) {
    float sine = sin(roll);
    float cosine = cos(roll);
    return float3(cosine * vector.x - sine * vector.y, sine * vector.x + cosine * vector.y, vector.z);
}

float3 fromBoxToWorld(Box box, float3 vector) {
    return turn(tilt(lean(vector, box.roll), box.pitch), box.yaw);
}

float3 fromWorldToBox(Box box, float3 vector) {
    return lean(tilt(turn(vector, -box.yaw), -box.pitch), -box.roll);
}

float3 boxColor(Box box) {
    return pow(float3(box.color & 255, box.color >> 8 & 255, box.color >> 16 & 255) / 255, 2.2);
}

/// The nearest box along a ray. Few enough boxes to simply try all of them, on any GPU.
void traceBoxes(Ray ray, uint box_count, inout Hit hit) {
    float nearest = hit.far;
    float3 normal = 0;
    uint which = box_count;
    for (uint i = 0; i < box_count; i++) {
        Box box = frame.boxes[i];
        float3 start = ray.from - box.center;
        float3 way = ray.direction;
        bool turned = box.yaw != 0 || box.pitch != 0 || box.roll != 0;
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
        if (enter > leave || leave < 0 || max(enter, 0) >= nearest) continue;

        which = i;
        nearest = max(enter, 0);
        float3 axis = enters.x == enter ? float3(1, 0, 0) : enters.y == enter ? float3(0, 1, 0) : float3(0, 0, 1);
        normal = turned ? fromBoxToWorld(box, axis * -sign(way)) : axis * -sign(way);
    }
    if (which < box_count) hit = { nearest, normal, boxColor(frame.boxes[which]), false };
}
