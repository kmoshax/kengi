// Things from files that a game puts somewhere.
import materials;
import seeing;
import shapes.layout;

static Shapes shapes = *(Shapes*)frame.pieces[shapes_place];

float3 turned(float4 by, float3 vector) {
    float3 across = 2 * cross(by.xyz, vector);
    return vector + by.w * across + cross(by.xyz, across);
}

float3 inWorld(Pose pose, float3 position) {
    return pose.at + turned(pose.turned, position);
}

struct ShapePoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    /// Where it is on the shape itself.
    float3 own : OWN;
    nointerpolation uint material : MATERIAL;
};

[shader("vertex")]
ShapePoint shapeVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) {
    Vertex corner = shapes.vertices[vertex];
    Pose pose = shapes.placed[number >> material_bits].now;

    ShapePoint output;
    output.world = inWorld(pose, corner.position);
    output.place = mul(frame.view, float4(output.world, 1));
    output.normal = turned(pose.turned, corner.normal);
    output.uv = corner.uv;
    output.own = corner.position;
    output.material = number & ((1 << material_bits) - 1);
    return output;
}

[shader("vertex")]
float4 shapeShadowVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) : SV_Position {
    return inShadowMap(inWorld(shapes.placed[number >> material_bits].now, shapes.vertices[vertex].position));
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
float4 shapePixel(ShapePoint input) : SV_Target {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 normal = normalize(input.normal);
    if (dot(normal, to_eye) < 0) normal = -normal;
    Look look = lookAt(shapes.materials[input.material], input, normal);
    float3 light = lit(input.world, normal, look.normal, to_eye, look.surface, input.place.xy, look.shade);
    return float4(hazy(light, -to_eye, far), 1);
}
