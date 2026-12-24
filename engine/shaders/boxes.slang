// Plain boxes, for a level without a map and for things the game draws.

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

float3 fromBoxToWorld(Box box, float3 vector) {
    return turn(tilt(vector, box.pitch), box.yaw);
}

float3 fromWorldToBox(Box box, float3 vector) {
    return tilt(turn(vector, -box.yaw), -box.pitch);
}

struct Corner {
    float3 position;
    float3 normal;
};

/// Only the three sides that face `toward` can be seen, so a box costs 18 vertices instead of 36.
Corner boxCorner(Box box, uint vertex, float3 toward) {
    static const float2 quad[6] = {
        float2(-1, -1), float2(1, -1), float2(1, 1),
        float2(-1, -1), float2(1, 1), float2(-1, 1),
    };

    uint axis = vertex / 6;
    float3 toward_in_box = fromWorldToBox(box, toward);
    float side = toward_in_box[axis] >= 0 ? 1 : -1;

    float3 normal = 0;
    normal[axis] = side;

    float3 position = normal;
    position[(axis + 1) % 3] = quad[vertex % 6].x;
    position[(axis + 2) % 3] = quad[vertex % 6].y;

    Corner corner;
    corner.position = box.center + fromBoxToWorld(box, position * box.size * 0.5);
    corner.normal = fromBoxToWorld(box, normal);
    return corner;
}

struct BoxPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    nointerpolation float3 normal : NORMAL;
    nointerpolation float3 color : COLOR;
};

[shader("vertex")]
BoxPoint boxVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    Box box = frame.boxes[which];
    Corner corner = boxCorner(box, vertex, frame.eye - box.center);

    BoxPoint output;
    output.place = mul(frame.view, float4(corner.position, 1));
    output.world = corner.position;
    output.normal = corner.normal;
    output.color = paint(box.color);
    return output;
}

[shader("vertex")]
float4 boxShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    Corner corner = boxCorner(frame.boxes[which], vertex, frame.sun_direction);
    return mul(frame.sun, float4(corner.position, 1));
}

[shader("fragment")]
float4 boxPixel(BoxPoint input) : SV_Target {
    float3 normal = input.normal;
    // Uneven plaster and dirt until there are real materials.
    float uneven = noise(input.world * 1.7) * 0.5 + noise(input.world * 7) * 0.3 + noise(input.world * 31) * 0.2;
    float3 surface_color = input.color * lerp(0.72, 1.18, uneven);

    float light = saturate(dot(normal, frame.sun_direction));
    float3 color = 0;
    if (light > 0) color += surface_color * frame.sun_light * light * sunlit(input.world, normal, input.place.xy);
    color += surface_color * bounced(input.world, normal);

    float3 from_eye = input.world - frame.eye;
    float far = length(from_eye);
    return float4(hazy(color, from_eye / far, far), 1);
}
