// Hills: near ones in small cells and far ones in large ones, without a seam between them.
import heights;
import hills.rays;
import materials;
import meadow;
import noise;
import seeing;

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
    return inShadowMap(hillPoint(vertex));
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

/// Grass covers its soil. Everything else is what the game says.
Look soilAt(Material soil, Place place, float pixel_size) {
    if (soil.kind != grass) return materialAt(soil, place);

    float3 tint = frame.blades_end > 0 ? frame.grass : soil.tint;
    float3 color = underGrass(tint, place.world.xz, length(place.world - frame.eye), pixel_size);
    return { { color, 0.9, 0, 0 }, place.normal, 1, 0.5 };
}

/// Each soil lies over the ones before it.
Look soilsAt(Place place, float pixel_size) {
    float4 covers = coversAt(place.world.xz);
    if (all(covers == 0)) return soilAt(hills.soils[0], place, pixel_size);

    float rough = softNoise(place.world.xz * 0.9, pixel_size * 0.9) - 0.5;
    float4 shares = saturate((covers + rough * 0.4 * smoothstep(0, 0.25, covers) - 0.5) * 3 + 0.5);

    // Nothing can be seen of those that lie below a closed one.
    int lowest = most_soils - 1;
    while (lowest > 0 && shares[lowest - 1] < 1) lowest--;
    Look look = soilAt(hills.soils[lowest], place, pixel_size);
    for (int i = lowest + 1; i < most_soils; i++) {
        float share = shares[i - 1];
        if (share > 0) look = over(look, soilAt(hills.soils[i], place, pixel_size), share);
    }
    return look;
}

/// Soil and grass are never shiny, which leaves out half of `lit`.
float3 matte(float3 world, float3 flat_normal, Look look, float2 pixel) {
    float facing = saturate(dot(look.normal, frame.sun_direction));
    float sun = facing > 0 && dot(flat_normal, frame.sun_direction) > 0 ? facing * sunlit(world, flat_normal, pixel) : 0;
    return look.surface.color * (frame.sun_light * sun + flashlight(world, look.normal) + bounced(world, look.normal) * look.shade);
}

[shader("fragment")]
float4 hillPixel(HillPoint input) : SV_Target {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float3 normal = groundNormal(groundAt(input.world.xz).slope);
    Place place = placeHere(input.world, normal);
    Look look = soilsAt(place, max(length(place.to_right), length(place.to_below)));
    return float4(hazy(matte(input.world, normal, look, input.place.xy), -to_eye, far), 1);
}
