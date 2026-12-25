// The map.
import materials;
import map.rays;
import seeing;
import sights;

static Map map = readMap();

struct MeshPoint {
    precise float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    nointerpolation uint material : MATERIAL;
};

[shader("vertex")]
MeshPoint meshVertex(uint vertex : SV_VertexID, uint material : SV_VulkanInstanceID) {
    Vertex corner = map.vertices[vertex];
    MeshPoint output;
    output.place = mul(frame.view, float4(corner.position, 1));
    output.world = corner.position;
    output.normal = corner.normal;
    output.uv = corner.uv;
    output.material = material;
    return output;
}

[shader("vertex")]
float4 meshShadowVertex(uint vertex : SV_VertexID) : SV_Position {
    return inShadowMap(map.vertices[vertex].position);
}

/// Holes between the wires of a netting.
bool isHole(float2 uv) {
    float2 to_wire = abs(frac(float2(uv.x + uv.y, uv.x - uv.y) * 12) - 0.5);
    return max(to_wire.x, to_wire.y) < 0.42;
}

/// What is made from numbers lies on a map as its file says, and so does what has rows, such as planks and tiles. All other scans are
/// laid on in a way that never repeats.
Look lookAt(Material material, Place place, float2 uv, float far) {
    if (isScan(material.kind)) {
        bool has_rows = scanOf(material).in_rows != 0;
        return has_rows ? materialAlong(material, place, float2(uv.x, -uv.y)) : materialAt(material, place);
    }

    Surface surface = surfaceOf(material, uv, max(length(ddx(uv)), length(ddy(uv))));
    float3 normal = normalize(lerp(bumped(place.world, place.normal, surface.height), place.normal, saturate(far / 40)));
    return { surface, normal, 1, 0.5 };
}

[shader("fragment")]
Told meshPixel(MeshPoint input) {
    Material material = map.materials[input.material];
    if (material.kind == netting) {
        if (isHole(input.uv)) discard;
    }

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 flat_normal = normalize(input.normal);
    if (dot(flat_normal, to_eye) < 0) flat_normal = -flat_normal;
    Look look = lookAt(material, placeHere(input.world, flat_normal), input.uv, far);
    return told(seenOf(look.surface, look.normal, look.shade));
}

/// Each lamp of the map looks around, four directions at a time. `thing` is the first of them.
[shader("compute")] [numthreads(64, 1, 1)]
void lookAround(uint3 id : SV_DispatchThreadID) {
    Lamp lamp = frame.lamps[thing + id.y];
    uint packed = 0;
    for (uint i = 0; i < 4; i++) {
        uint index = id.x * 4 + i;
        Ray ray = { lamp.position, fromSquare((float2(index % sight_size, index / sight_size) + 0.5) / sight_size) };
        Hit hit = nothingWithin(lamp.reach);
        traceMap(ray, hit);
        packed |= uint(ceil(hit.far / lamp.reach * 255)) << (i * 8);
    }
    lamp.sights[id.x] = packed;
}
