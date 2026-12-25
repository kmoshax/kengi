// Hills: near ones in small cells and far ones in large ones, without a seam between them.
import heights;
import hills.rays;
import lit;
import meadow;
import noise;

static Hills hills = readHills();

struct HillPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
};

/// How much larger than the smallest patch this one is, as a power of two. `numbers` say which one of that size.
static uint level = thing;

/// The corners of a patch lie row by row. With the distance every second one moves to the one before it. When all have, the patch
/// looks exactly like a part of the next larger one.
float3 hillPoint(uint vertex) {
    static const int row = patch_cells + 1;
    static const float moves_from = 0.72;
    static const float moves_to = 0.97;

    float cell = smallest_cell << level;
    float width = cell * patch_cells;
    float2 corner = float2(vertex % row, vertex / row);
    float2 place = float2(numbers) * width - int(frame.heights_side * heights_apart / 2) + corner * cell;

    float far = length(float3(place.x, groundAt(place).height, place.y) - frame.eye);
    float moved = saturate((far / (width * reach_of_width) - moves_from) / (moves_to - moves_from));
    place -= frac(corner / 2) * 2 * cell * moved;
    return float3(place.x, groundAt(place).height, place.y);
}

[shader("vertex")]
HillPoint hillVertex(uint vertex : SV_VertexID) {
    HillPoint output;
    output.world = hillPoint(vertex);
    output.place = mul(frame.view, float4(output.world, 1));
    return output;
}

[shader("vertex")]
float4 hillShadowVertex(uint vertex : SV_VertexID) : SV_Position {
    return mul(frame.sun, float4(hillPoint(vertex), 1));
}

/// How much of each soil but the first lies there, before the edges between them are made rough.
float4 coversAt(float2 place) {
    int side = int(frame.heights_side);
    float2 in_points = place / heights_apart + side / 2;
    int2 first = int2(floor(in_points));
    float2 part = in_points - first;
    float4 covers = 0;
    for (int i = 0; i < 4; i++) {
        int2 offset = int2(i & 1, i >> 1);
        int2 at = clamp(first + offset, 0, side - 1);
        uint packed = hills.covers[at.y * side + at.x];
        float2 near = lerp(1 - part, part, offset);
        covers += near.x * near.y * float4(packed & 255, packed >> 8 & 255, packed >> 16 & 255, packed >> 24) / 255;
    }
    return covers;
}

/// What lies on steep ground is seen from the side.
float2 onSoil(float3 world, float3 normal) {
    if (normal.y > 0.6) return world.xz;
    return abs(normal.x) > abs(normal.z) ? world.zy : world.xy;
}

Surface soilAt(Material soil, float3 world, float3 normal, float pixel_size) {
    Surface surface = surfaceOf(soil, onSoil(world, normal), pixel_size);
    if (soil.kind == grass) surface.color = meadowColor(soil.tint, world.xz, pixel_size);
    return surface;
}

/// Each soil lies over the ones before it.
Surface surfaceAt(float3 world, float3 normal, float pixel_size) {
    Surface surface = soilAt(hills.soils[0], world, normal, pixel_size);
    float4 covers = coversAt(world.xz);
    float rough = softNoise(world.xz * 0.9, pixel_size * 0.9) * 0.6 + softNoise(world.xz * 5, pixel_size * 5) * 0.4 - 0.5;
    float soft = clamp(pixel_size * 0.2, 0.08, 0.5);
    for (int i = 1; i < most_soils; i++) {
        float share = smoothstep(0.5 - soft, 0.5 + soft, covers[i - 1] + rough * 0.5 * smoothstep(0, 0.25, covers[i - 1]));
        if (share <= 0) continue;
        Surface above = soilAt(hills.soils[i], world, normal, pixel_size);
        surface.color = lerp(surface.color, above.color, share);
        surface.rough = lerp(surface.rough, above.rough, share);
        surface.height = lerp(surface.height, above.height, share);
    }
    return surface;
}

[shader("fragment")]
float4 hillPixel(HillPoint input) : SV_Target {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 smooth_normal = groundNormal(groundAt(input.world.xz).slope);
    float pixel_size = max(length(ddx(input.world)), length(ddy(input.world)));
    Surface surface = surfaceAt(input.world, smooth_normal, pixel_size);
    float3 normal = lerp(bumped(input.world, smooth_normal, surface.height), smooth_normal, saturate(far / 60));
    normal = normalize(normal);
    return float4(hazy(lit(input.world, smooth_normal, normal, to_eye, surface, input.place.xy, 1), -to_eye, far), 1);
}
