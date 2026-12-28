// The map.
import glass;
import light;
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
    /// What the colour of its material is multiplied with there.
    float3 dye : DYE;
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
    output.dye = copy.dye * float3(corner.color & 255, corner.color >> 8 & 255, corner.color >> 16 & 255) / 255.0;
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

/// How much of the pixel is there.
float coverOfMap(Material material, float2 uv) {
    return coverAt(material, isPainted(scanOf(material)) ? uv : uv * scanOf(material).per_metre);
}

[shader("fragment")]
void holeShadowPixel(HolePoint input) {
    if (!isCovered(coverOfMap(map.materials[input.material], input.uv), input.uv, 0)) discard;
}

Shining toldOfMap(MeshPoint input) {
    float3 flat_normal = normalize(input.normal);
    if (dot(flat_normal, frame.eye - input.world) < 0) flat_normal = -flat_normal;
    Look look = materialOn(map.materials[input.material], placeHere(input.world, flat_normal), input.uv);
    look.surface.color *= input.dye;
    if (look.glass <= 0 && all(look.shining <= 0)) return onlyLit(seenOf(look.surface, look.normal, look.shade));

    float3 to_eye = normalize(frame.eye - input.world);
    return sending(litBehindGlass(input.world, flat_normal, look, to_eye, input.place.xy), look.normal, 0, 0);
}

[shader("fragment")]
Shining meshPixel(MeshPoint input) {
    return toldOfMap(input);
}

/// The sun shines through it from behind, and one side is as good as the other.
Seen leafOfMap(MeshPoint input) {
    Material sheet = map.materials[input.material];
    Leaf leaf = leafAt(sheet, input.uv * scanOf(sheet).per_metre);
    return { leaf.color * input.dye, leaf.rough, normalize(input.normal), thin, leaf.through, 1, 1 };
}

[shader("fragment")]
Shining holePixel(MeshPoint input) {
    Material material = map.materials[input.material];
    if (!isCovered(coverOfMap(material, input.uv), input.uv, frame.turn)) discard;
    return isLeaf(material) ? onlyLit(leafOfMap(input)) : toldOfMap(input);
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

/// How near the first wall is in a direction, whose place on the square is counted in patches.
float nearestWall(Lamp lamp, float2 place) {
    float3 direction = fromSquare(clamp(place / sight_size, 0, 1));
    Ray ray = { lamp.position + direction * lamp.radius, direction };
    Hit hit = nothingWithin(lamp.reach);
    traceMap(ray, hit);
    return hit.far < lamp.reach ? nearnessOf(direction * (lamp.radius + hit.far)) : 0;
}

/// Looks at three by three places from one corner of a patch to the other. Where all of them are on one flat wall, each is as far from the
/// middle as the slope says.
uint lookThrough(Lamp lamp, int2 patch) {
    float seen[9];
    float nearest = 0;
    float farthest = 1;
    for (int i = 0; i < 9; i++) {
        seen[i] = nearestWall(lamp, patch + float2(i % 3, i / 3) / 2);
        nearest = max(nearest, seen[i]);
        farthest = min(farthest, seen[i]);
    }

    float middle = seen[4];
    float2 slope = float2(seen[5] - seen[3], seen[7] - seen[1]);
    bool is_flat = middle > 0 && all(abs(slope) < steepest * middle);
    for (int i = 0; i < 9; i++) {
        float here = middle + dot(slope, float2(i % 3, i / 3) / 2 - 0.5);
        is_flat = is_flat && abs(seen[i] - here) < 0.0005 * middle;
    }
    if (is_flat) return packedFlat(middle, slope);

    // Between those places the walls go on, and come a little nearer or go farther away.
    static const float between = 0.1;
    return packedWalls(nearest * (1 + between), farthest * (1 - between));
}

/// Each lamp of the map looks around. `thing` is the first of them.
[shader("compute")] [numthreads(64, 1, 1)]
void lookAround(uint3 id : SV_DispatchThreadID) {
    Lamp lamp = frame.lamps[thing + id.y];
    lamp.sights[id.x] = lookThrough(lamp, int2(id.x % sight_size, id.x / sight_size));
}
