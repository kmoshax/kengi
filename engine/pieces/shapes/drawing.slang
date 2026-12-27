// Things from files that a game puts somewhere.
import front;
import glass;
import light;
import materials;
import moving;
import seeing;
import seen;
import shapes.layout;

static Shapes shapes = *(Shapes*)frame.pieces[shapes_place];

float3 turned(float4 by, float3 vector) {
    float3 across = 2 * cross(by.xyz, vector);
    return vector + by.w * across + cross(by.xyz, across);
}

float3 inWorld(Pose pose, float3 position) {
    return pose.at + turned(pose.turned, position);
}

/// The one that a thing with this number belongs to.
Placed placedOf(uint number) {
    uint place = number >> material_bits;
    return place < max_shown ? shapes.placed[place] : shapes.still[place - max_shown];
}

struct ShapePoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    float2 uv : UV;
    /// Where it is on the shape itself.
    float3 own : OWN;
    float3 dye : DYE;
    nointerpolation uint material : MATERIAL;
    nointerpolation uint is_in_front : IS_IN_FRONT;
};

[shader("vertex")]
ShapePoint shapeVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) {
    Vertex corner = shapes.vertices[vertex];
    Placed placed = placedOf(number);
    Pose pose = placed.now;

    ShapePoint output;
    output.world = inWorld(pose, corner.position);
    output.before = inWorld(placed.before, corner.position);
    output.place = mul(frame.view, float4(output.world, 1));
    if (placed.is_in_front != 0) output.place = broughtToFront(output.place);
    output.is_in_front = placed.is_in_front;
    output.normal = turned(pose.turned, corner.normal);
    output.uv = corner.uv;
    output.own = corner.position;
    float3 own_dye = float3(corner.color & 255, corner.color >> 8 & 255, corner.color >> 16 & 255) / 255.0;
    output.dye = own_dye * lerp(1, placed.dye, (corner.color >> 24) / 255.0);
    output.material = number & ((1 << material_bits) - 1);
    return output;
}

[shader("vertex")]
float4 shapeShadowVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) : SV_Position {
    return inShadowMap(inWorld(placedOf(number).now, shapes.vertices[vertex].position));
}

/// Grain and scratches run as the file says, because somebody made this thing.
Look lookAt(Material material, ShapePoint input, float3 normal) {
    Place place = placeHere(input.world, normal);
    if (!isScan(material.kind)) return materialAlong(material, place, input.uv);

    // Whatever is uneven about it moves along with it.
    place.world = input.own;
    return materialAlong(material, place, float2(input.uv.x, -input.uv.y));
}

[shader("fragment")]
Told shapePixel(ShapePoint input) {
    float3 normal = normalize(input.normal);
    if (dot(normal, frame.eye - input.world) < 0) normal = -normal;
    Look look = lookAt(shapes.materials[input.material], input, normal);
    look.surface.color *= input.dye;
    Seen seen = seenOf(look.surface, look.normal, look.shade);
    seen.moved = movedFrom(input.before, input.is_in_front != 0 ? placeInFront(input.world) : input.world);
    return told(seen);
}

[shader("fragment")]
float4 clearShapePixel(ShapePoint input) : SV_Target {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 normal = normalize(input.normal);
    if (dot(normal, to_eye) < 0) normal = -normal;
    float3 tint = shapes.materials[input.material].tint;
    float4 pane = clearPane(tint, placeHere(input.world, normal), input.uv * float2(1, -1), to_eye, input.place.xy);
    return float4(hazy(pane.rgb, -to_eye, far), pane.a);
}
