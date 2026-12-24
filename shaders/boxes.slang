// Plain boxes, for a level without a map and for things the game draws.

float3 turn(float3 v, float yaw) {
    float s = sin(yaw), c = cos(yaw);
    return float3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}

float3 tilt(float3 v, float pitch) {
    float s = sin(pitch), c = cos(pitch);
    return float3(v.x, c * v.y - s * v.z, s * v.y + c * v.z);
}
/// From the box to the world, and back.
float3 outOf(Box b, float3 v) { return turn(tilt(v, b.pitch), b.yaw); }
float3 into(Box b, float3 v) { return tilt(turn(v, -b.yaw), -b.pitch); }

struct Corner { float3 position; float3 normal; };

/// Only the three sides that face `from` can be seen, so a box costs 18 vertices instead of 36.
Corner corner(Box b, uint vertex, float3 toward) {
    static const float2 quad[6] = { float2(-1,-1), float2(1,-1), float2(1,1), float2(-1,-1), float2(1,1), float2(-1,1) };
    uint axis = vertex / 6;
    float3 local = into(b, toward);
    float side = local[axis] >= 0 ? 1 : -1;
    float3 n = 0; n[axis] = side;
    float3 p = n;
    p[(axis + 1) % 3] = quad[vertex % 6].x;
    p[(axis + 2) % 3] = quad[vertex % 6].y;
    Corner o;
    o.position = b.center + outOf(b, p * b.size * 0.5);
    o.normal = outOf(b, n);
    return o;
}

struct Point {
    float4 place : SV_Position;
    float3 world : WORLD;
    nointerpolation float3 normal : NORMAL;
    nointerpolation float3 color : COLOR;
};

[shader("vertex")]
Point boxVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    Box b = frame.boxes[which];
    Corner c = corner(b, vertex, frame.eye - b.center);
    Point o;
    o.place = mul(frame.view, float4(c.position, 1));
    o.world = c.position;
    o.normal = c.normal;
    o.color = paint(b.color);
    return o;
}

[shader("vertex")]
float4 boxShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    Corner c = corner(frame.boxes[which], vertex, frame.sun_direction);
    return mul(frame.sun, float4(c.position, 1));
}

[shader("fragment")]
float4 boxPixel(Point p) : SV_Target {
    float3 n = p.normal;
    // Uneven plaster and dirt until there are real materials.
    float rough = noise(p.world * 1.7) * 0.5 + noise(p.world * 7) * 0.3 + noise(p.world * 31) * 0.2;
    float3 albedo = p.color * lerp(0.72, 1.18, rough);
    float light = saturate(dot(n, frame.sun_direction));
    float3 c = 0;
    if (light > 0) c += albedo * frame.sun_light * light * sunlit(p.world, n, p.place.xy);
    c += albedo * bounced(p.world, n);
    float3 d = p.world - frame.eye;
    float far = length(d);
    return float4(hazy(c, d / far, far), 1);
}
