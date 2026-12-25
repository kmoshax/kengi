// Plain boxes, for a level without a map and for things the game draws.
import noise;
import box_rays;
import moving;
import seeing;
import seen;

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
    float3 before : BEFORE;
    nointerpolation float3 normal : NORMAL;
    nointerpolation float3 color : COLOR;
};

/// Where a place on a box was in the last picture.
float3 onBoxBefore(Box box, BoxBefore was, float3 place) {
    float3 in_box = fromWorldToBox(box, place - box.center);
    box.yaw = was.yaw;
    box.pitch = was.pitch;
    box.roll = was.roll;
    return was.center + fromBoxToWorld(box, in_box);
}

[shader("vertex")]
BoxPoint boxVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    Box box = frame.boxes[which];
    Corner corner = boxCorner(box, vertex, frame.eye - box.center);

    BoxPoint output;
    output.place = mul(frame.view, float4(corner.position, 1));
    output.world = corner.position;
    output.before = onBoxBefore(box, frame.boxes_before[which], corner.position);
    output.normal = corner.normal;
    output.color = boxColor(box);
    return output;
}

[shader("vertex")]
float4 boxShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    Corner corner = boxCorner(frame.boxes[which], vertex, frame.sun_direction);
    return inShadowMap(corner.position);
}

[shader("fragment")]
Told boxPixel(BoxPoint input) {
    // Uneven plaster and dirt until there are real materials.
    float uneven = noise(input.world * 1.7) * 0.5 + noise(input.world * 7) * 0.3 + noise(input.world * 31) * 0.2;
    Seen seen = { input.color * lerp(0.72, 1.18, uneven), 0.9, input.normal };
    seen.moved = movedFrom(input.before, input.world);
    return told(seen);
}
