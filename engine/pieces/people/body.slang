// The body that everything on somebody sits on: its points, moved by the face and the bones.
__exported import frame;
__exported import people.layout;
import front;
import moving;
import seeing;

/// Whose triangle it is, and which part of the body. Every shader first calls `find` with the number of the instance.
static uint whose = 0;
static Cast* cast = nullptr;
static uint own_joint = 0;
static uint toon_index = 0;

void find(uint instance) {
    whose = instance;
    cast = (Cast*)frame.pieces[people_place] + (instance >> part_bits);
    Part part = cast.parts[instance & ((1 << part_bits) - 1)];
    own_joint = part.first_joint;
    toon_index = part.toon;
}

struct Posed {
    float3 world;
    /// Where it was in the last picture.
    float3 before;
    float3 normal;
    Bone bone;
    Vertex from;
};

/// The four bones that hold a point, mixed by how much each one pulls.
Bone mixedBone(Vertex vertex, Bone* joints) {
    Bone mixed = { float4(0), float4(0), float4(0) };
    for (uint i = 0; i < 4; i++) {
        float weight = (vertex.weights >> (8 * i) & 255) / 255.0;
        if (weight == 0) continue;

        Bone joint = joints[vertex.joints >> (8 * i) & 255];
        mixed.x += joint.x * weight;
        mixed.y += joint.y * weight;
        mixed.z += joint.z * weight;
    }
    return mixed;
}

/// Where a direction of the resting body points now.
float3 turned(Bone bone, float3 direction) {
    return normalize(float3(dot(bone.x.xyz, direction), dot(bone.y.xyz, direction), dot(bone.z.xyz, direction)));
}

float3 carried(Bone bone, float3 position) {
    float4 resting = float4(position, 1);
    return float3(dot(bone.x, resting), dot(bone.y, resting), dot(bone.z, resting));
}

/// Moves one point with the face and the bones.
Posed posed(uint which, uint first_joint) {
    Posed output;
    output.from = which < cast.own_first ? cast.vertices[which] : cast.own[which - cast.own_first];
    float3 position = output.from.position;
    float3 normal = output.from.normal;
    uint soft_index = which - cast.soft_first;
    if (soft_index < cast.soft_count) {
        position += cast.soft[soft_index].position;
        normal += cast.soft[soft_index].normal;
    }

    output.bone = mixedBone(output.from, cast.joints + first_joint);
    output.world = carried(output.bone, position);
    output.before = is_shadow ? output.world : carried(mixedBone(output.from, cast.joints_before + first_joint), position);
    output.normal = turned(output.bone, normal);
    return output;
}

/// Where light falls on a place, and where it is drawn.
float3 placeInLight(float3 world) {
    return cast.is_in_front != 0 ? placeInFront(world) : world;
}

float4 toScreen(float3 world) {
    float4 place = mul(frame.view, float4(world, 1));
    return cast.is_in_front != 0 ? broughtToFront(place) : place;
}

/// Four numbers from 0 to 1.
float4 fromBytes(uint bytes) {
    return float4(bytes & 255, bytes >> 8 & 255, bytes >> 16 & 255, bytes >> 24) / 255.0;
}

/// Reads one of the character's pictures, or gives `without` if the material has none.
float4 sampled(int map, float2 uv, float4 without) {
    return map < 0 ? without : pictures[NonUniformResourceIndex(cast.picture + map)].Sample(tiled, uv);
}
