// The map.
import lit;
import map.rays;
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
    return mul(frame.sun, float4(map.vertices[vertex].position, 1));
}

/// Holes between the wires of a fence.
bool isFenceHole(float2 uv) {
    float2 to_wire = abs(frac(float2(uv.x + uv.y, uv.x - uv.y) * 12) - 0.5);
    return max(to_wire.x, to_wire.y) < 0.42;
}

[shader("fragment")]
float4 meshPixel(MeshPoint input) : SV_Target {
    Material material = map.materials[input.material];
    float pixel_size = max(length(ddx(input.uv)), length(ddy(input.uv)));
    if (material.kind == fence) {
        if (isFenceHole(input.uv)) discard;
    }
    Surface surface = surfaceOf(material, input.uv, pixel_size);

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 flat_normal = normalize(input.normal);
    if (dot(flat_normal, to_eye) < 0) flat_normal = -flat_normal;
    float3 normal = lerp(bumped(input.world, flat_normal, surface.height), flat_normal, saturate(far / 40));
    normal = normalize(normal);
    return float4(hazy(lit(input.world, flat_normal, normal, to_eye, surface, input.place.xy, 1), -to_eye, far), 1);
}

/// Each lamp looks around, one direction at a time.
[shader("compute")] [numthreads(64, 1, 1)]
void lookAround(uint3 id : SV_DispatchThreadID) {
    int2 at = int2(id.x % sight_size, id.x / sight_size);
    Lamp lamp = frame.lamps[id.y];
    Ray ray = { lamp.position, fromSquare((at + 0.5) / sight_size) };
    Hit hit = nothingWithin(lamp.reach);
    traceMap(ray, hit);
    frame.sights[sightIndex(id.y, at)] = hit.far;
}
