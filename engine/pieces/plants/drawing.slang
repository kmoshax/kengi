// Chooses which plants can be seen, and draws them.
import light;
import plants.herbs;

static const float half_square = square * 0.5;

/// Whether anything of a ball is in the picture.
bool isSeen(float3 middle, float radius) {
    float3 way = middle - frame.eye;
    float ahead = dot(way, frame.forward);
    float aside = abs(dot(way, frame.right));
    float above = abs(dot(way, frame.up));
    return ahead > -radius && aside <= ahead * frame.tan_x + radius * sqrt(1 + frame.tan_x * frame.tan_x)
        && above <= ahead * frame.tan_y + radius * sqrt(1 + frame.tan_y * frame.tan_y);
}

[shader("compute")] [numthreads(8, 8, 1)]
void lightHerbs(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy > near_squares)) return;

    float2 place = (plants.corner + int2(id.xy)) * square;
    Ground ground = groundAt(place);
    float3 position = float3(place.x, ground.height + 0.5, place.y);
    plants.lights[id.y * (near_squares + 1) + id.x] .color = bounced(position, groundNormal(ground.slope));
}

[shader("compute")] [numthreads(8, 8, 1)]
void chooseBlades(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy >= near_squares)) return;

    int2 at = plants.corner + int2(id.xy);
    bool is_bare = squareAt(at).w == 0 && squareAt(at + int2(1, 0)).w == 0 && squareAt(at - int2(1, 0)).w == 0 && squareAt(at + int2(0, 1)).w == 0 && squareAt(at - int2(0, 1)).w == 0;
    if (is_bare) return;

    float2 place = (at + 0.5) * square;
    float3 middle = float3(place.x, groundAt(place).height + 0.4, place.y);
    static const float radius = square * 0.9;
    if (!isSeen(middle, radius)) return;

    float far = max(0, length(middle - frame.eye) - radius);
    if (far > frame.blades_end) return;
    uint count = uint(ceil(bladesAt(far) / bunch));

    static const float detailed = 14;
    bool is_near = far < detailed;
    uint first;
    InterlockedAdd(plants.draws[is_near ? blades_near : blades_far].count, count, first);
    uint list = is_near ? 0 : most_bunches / 2;
    for (uint i = 0; i < count && first + i < most_bunches / 2; i++) plants.bunches[list + first + i] = id.x | id.y << 8 | i << 16;
}

[shader("vertex")]
BladePoint bladeVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    // `thing` is how many pieces a blade has.
    uint corners = thing * 2 + 1;
    uint packed = plants.bunches[which];
    int2 at = plants.corner + int2(packed & 255, packed >> 8 & 255);
    uint index = (packed >> 16) * bunch + vertex / corners;
    return pointOf(bladeAt(at, index), onStrip(vertex % corners, thing));
}

[shader("fragment")]
float4 bladePixel(BladePoint input) : SV_Target {
    return bladeColor(input);
}
