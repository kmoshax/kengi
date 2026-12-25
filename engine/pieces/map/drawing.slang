// The map.
import glass;
import map.rays;
import seeing;
import sights;

static Map map = readMap();

uint materialOfThing(uint number) {
    return number & ((1 << material_bits) - 1);
}

struct MeshPoint {
    precise float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    /// How bright its material is there.
    float dye : DYE;
    nointerpolation uint material : MATERIAL;
};

/// Which way something of a copy looks in the world.
float3 turned(Copy copy, float3 way) {
    return copy.right * way.x + copy.up * way.y + copy.back * way.z;
}

float3 inWorld(Copy copy, float3 position) {
    return copy.position + turned(copy, position);
}

[shader("vertex")]
MeshPoint meshVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) {
    Vertex corner = map.vertices[vertex];
    Copy copy = map.copies[number >> material_bits];
    MeshPoint output;
    output.world = inWorld(copy, corner.position);
    output.place = mul(frame.view, float4(output.world, 1));
    output.normal = turned(copy, corner.normal);
    output.uv = corner.uv;
    output.dye = (corner.color & 255) / 255.0;
    output.material = materialOfThing(number);
    return output;
}

[shader("vertex")]
float4 meshShadowVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) : SV_Position {
    return inShadowMap(inWorld(map.copies[number >> material_bits], map.vertices[vertex].position));
}

/// Of the pictures on it, for shadows of what has holes.
struct HolePoint {
    precise float4 place : SV_Position;
    float2 uv : UV;
    nointerpolation uint material : MATERIAL;
};

[shader("vertex")]
HolePoint holeShadowVertex(uint vertex : SV_VertexID, uint number : SV_VulkanInstanceID) {
    return { meshShadowVertex(vertex, number), map.vertices[vertex].uv, materialOfThing(number) };
}

/// The wires of a netting that is made from numbers, 12 for each metre.
float wiresAt(float2 uv) {
    float2 across = float2(uv.x + uv.y, uv.x - uv.y) * 12;
    float2 to_wire = 0.5 - abs(frac(across) - 0.5);
    float pixel = max(length(ddx(across)), length(ddy(across)));
    // Narrower than a pixel they cover a part of it.
    float2 covered = saturate((0.08 - to_wire) / max(pixel, 1e-4) + 0.5);
    float share = saturate(pixel - 0.5);
    float2 far = lerp(covered, float2(0.16), share);
    return max(far.x, far.y) + min(far.x, far.y) * (1 - max(far.x, far.y));
}

/// How much of the pixel is there.
float coverOfMap(Material material, float2 uv) {
    if (material.kind == netting) return wiresAt(uv);
    return coverAt(material, isPainted(scanOf(material)) ? uv : uv * scanOf(material).per_metre);
}

[shader("fragment")]
void holeShadowPixel(HolePoint input) {
    if (samplesOf(coverOfMap(map.materials[input.material], input.uv), input.uv) % 2 == 0) discard;
}

float4 colorOfMap(MeshPoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 flat_normal = normalize(input.normal);
    if (dot(flat_normal, to_eye) < 0) flat_normal = -flat_normal;
    Look look = materialOn(map.materials[input.material], placeHere(input.world, flat_normal), input.uv);
    look.surface.color *= input.dye;
    float3 light = litBehindGlass(input.world, flat_normal, look, to_eye, input.place.xy);
    return float4(hazy(light, -to_eye, far), 1);
}

[shader("fragment")]
float4 meshPixel(MeshPoint input) : SV_Target {
    return colorOfMap(input);
}

[shader("fragment")]
float4 holePixel(MeshPoint input, out uint samples : SV_Coverage) : SV_Target {
    samples = samplesOf(coverOfMap(map.materials[input.material], input.uv), input.uv);
    if (samples == 0) discard;
    return colorOfMap(input);
}

[shader("fragment")]
float4 clearPixel(MeshPoint input) : SV_Target {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 flat_normal = normalize(input.normal);
    if (dot(flat_normal, to_eye) < 0) flat_normal = -flat_normal;
    float3 tint = map.materials[input.material].tint;
    float4 pane = clearPane(tint, placeHere(input.world, flat_normal), input.uv * float2(1, -1), to_eye, input.place.xy);
    return float4(hazy(pane.rgb, -to_eye, far), pane.a);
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
