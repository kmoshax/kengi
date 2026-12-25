// A world of blocks, its water and glass.
import noise;
import blocks.rays;
import lit;
import world;

static Land land = readLand();

/// Instead of a side: a large piece of the water around the world. See Face in layout.zig.
static const uint sea_side = 7;
/// Sides go by twos along x, y and z: first the one that looks ahead, then the one that looks back.
static const uint top_side = 2;

/// Water is not quite as high as a block.
static const float water_height = 0.87;

uint sideOf(Face face) {
    return face.place >> 24;
}

Kind kindOf(Face face) {
    return land.kinds[face.look & 255];
}

float3 sideNormal(uint side) {
    float3 normal = 0;
    normal[side / 2] = side % 2 == 0 ? 1 : -1;
    return normal;
}

static const float2 land_quad[6] = {
    float2(0, 0), float2(1, 0), float2(1, 1),
    float2(0, 0), float2(1, 1), float2(0, 1),
};

/// The sea around the world: before and behind it, then at its sides.
float3 seaPoint(Face face, uint vertex, out float3 normal) {
    static const float far = 1500;

    uint which = face.place & 255;
    float2 half_size = float2(land.size.xz) / 2;
    float2 low = -far;
    float2 high = far;
    if (which == 0) high.y = -half_size.y;
    if (which == 1) low.y = half_size.y;
    if (which >= 2) {
        low.y = -half_size.y;
        high.y = half_size.y;
    }
    if (which == 2) high.x = -half_size.x;
    if (which == 3) low.x = half_size.x;

    float2 position = lerp(low, high, land_quad[vertex % 6]);
    normal = float3(0, 1, 0);
    return float3(position.x, (face.place >> 8 & 255) + water_height, position.y);
}

/// Whether this is water with something else above it.
bool isWaterSurface(Face face, int3 block) {
    return kindOf(face).surface == water && cellAt(land, block + int3(0, 1, 0)) != (face.look & 255);
}

float3 landPoint(uint vertex, out float3 normal) {
    Face face = land.faces[vertex / 6];
    if (sideOf(face) == sea_side) return seaPoint(face, vertex, normal);

    uint axis = sideOf(face) / 2;
    bool looks_ahead = sideOf(face) % 2 == 0;
    float2 on_side = land_quad[vertex % 6];
    int3 block = int3(face.place & 255, face.place >> 8 & 255, face.place >> 16 & 255);
    float3 position = block;
    position[axis] += looks_ahead ? 1 : 0;
    position[(axis + 1) % 3] += on_side.x;
    position[(axis + 2) % 3] += on_side.y;
    normal = sideNormal(sideOf(face));

    bool at_top = position.y > block.y;
    if (at_top && isWaterSurface(face, block)) position.y = block.y + water_height;
    return position + landCorner(land);
}

struct LandPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    nointerpolation uint which : WHICH;
};

[shader("vertex")]
LandPoint landVertex(uint vertex : SV_VulkanVertexID) {
    LandPoint output;
    float3 normal;
    output.world = landPoint(vertex, normal);
    output.which = vertex / 6;
    // Sides that look away are never seen, so they shrink to nothing.
    output.place = dot(frame.eye - output.world, normal) > 0 ? mul(frame.view, float4(output.world, 1)) : float4(0);
    return output;
}

[shader("vertex")]
float4 landShadowVertex(uint vertex : SV_VulkanVertexID) : SV_Position {
    float3 normal;
    float3 position = landPoint(vertex, normal);
    return dot(frame.sun_direction, normal) > 0 ? mul(frame.sun, float4(position, 1)) : float4(0);
}

/// A lamp: bright in the middle, with a dark frame. `on_side` goes from 0 to 1 over the side of the block.
float3 lampColor(Kind kind, float2 on_side, float pixel_size) {
    float2 to_edge = 0.5 - abs(on_side - 0.5);
    float inside = smoothstep(0.06, 0.09 + pixel_size, min(to_edge.x, to_edge.y));
    return lerp(float3(0.05, 0.035, 0.02), kind.color * kind.glow * (0.35 + 1.2 * min(to_edge.x, to_edge.y)), inside);
}

/// Grass hangs over the soil below it.
void showSoilBelowGrass(float height, float2 uv, float pixel_size, inout Surface surface) {
    float above_edge = frac(height) - 0.62 - 0.35 * (softNoise(float2(uv.x * 7, 0.5), pixel_size * 7) - 0.5);
    Material soil_material = { float3(0.32, 0.20, 0.12), soil };
    Surface below = surfaceOf(soil_material, uv, pixel_size);
    if (above_edge < 0) {
        surface = below;
        surface.color *= lerp(0.6, 1, saturate(-above_edge * 6));
    }
}

/// Edges that stick out are worn round, so they catch the light. `across` and `along` are the two axes of the side.
float3 wornRound(float3 normal, Face face, float2 on_side, uint across, uint along, float2 uv, float pixel_size) {
    float width = 0.055 + 0.05 * softNoise(uv * 2, pixel_size * 2);
    uint round_edges = face.look >> 16;
    if ((round_edges & 1) != 0) normal[across] -= pow(saturate(1 - on_side.x / width), 2);
    if ((round_edges & 2) != 0) normal[across] += pow(saturate(1 - (1 - on_side.x) / width), 2);
    if ((round_edges & 4) != 0) normal[along] -= pow(saturate(1 - on_side.y / width), 2);
    if ((round_edges & 8) != 0) normal[along] += pow(saturate(1 - (1 - on_side.y) / width), 2);
    return normalize(normal);
}

/// How little is in the way of the sky, between the four corners of the side.
float openness(Face face, float2 on_side) {
    float4 corners = float4(face.look >> 8 & 3, face.look >> 10 & 3, face.look >> 12 & 3, face.look >> 14 & 3) / 3;
    return lerp(lerp(corners.x, corners.y, on_side.x), lerp(corners.z, corners.w, on_side.x), on_side.y);
}

[shader("fragment")]
float4 landPixel(LandPoint input) : SV_Target {
    Face face = land.faces[input.which];
    Kind kind = kindOf(face);
    uint axis = sideOf(face) / 2;
    uint across = (axis + 1) % 3;
    uint along = (axis + 2) % 3;
    float3 flat_normal = sideNormal(sideOf(face));

    float3 in_land = input.world - landCorner(land);
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float2 block = float2((face.place >> (8 * across)) & 255, (face.place >> (8 * along)) & 255);
    float2 on_side = saturate(float2(in_land[across], in_land[along]) - block);
    float2 uv = axis == 0 ? float2(in_land.z, in_land.y) : axis == 1 ? in_land.xz : in_land.xy;
    float pixel_size = max(length(ddx(uv)), length(ddy(uv)));
    if (kind.glow > 0) return float4(hazy(lampColor(kind, on_side, pixel_size), -to_eye, far), 1);

    Material material = { kind.color, kind.surface };
    Surface surface = surfaceOf(material, uv, pixel_size);
    if (kind.surface == grass && axis != 1) showSoilBelowGrass(in_land.y, uv, pixel_size, surface);

    float3 normal = lerp(bumped(input.world, flat_normal, surface.height), flat_normal, saturate(far / 45));
    normal = wornRound(normal, face, on_side, across, along, uv, pixel_size);
    float open = lerp(0.35, 1, openness(face, on_side));
    return float4(hazy(lit(input.world, flat_normal, normal, to_eye, surface, input.place.xy, open), -to_eye, far), 1);
}

/// What a mirror would show in this direction.
float3 mirrored(float3 position, float3 direction) {
    if (!is_strong) return lerp(bounced(position, direction), sky(direction), saturate(direction.y * 3));

    static const float reach = 150;
    Hit hit = nothingWithin(reach);
    Ray ray = { position, direction };
    traceWorld(ray, hit);
    if (hit.far >= reach) return heaven(direction);

    float3 hit_position = position + direction * hit.far + hit.normal * 0.02;
    float sun = saturate(dot(hit.normal, frame.sun_direction));
    if (sun > 0) sun *= sunlit(hit_position, hit.normal, float2(0));
    return hazy(hit.color * (frame.sun_light * sun + bounced(hit_position, hit.normal)), direction, hit.far);
}

float waveHeight(float2 large, float2 small, float pixel_size) {
    return softNoise(large, pixel_size) + 0.5 * softNoise(small, pixel_size);
}

float3 waveNormal(float2 position, float up, float pixel_size, float far) {
    float time = frame.time;
    // Far away the waves lie flat, so they do not flicker.
    float strength = exp(-far * 0.02);
    float2 large = position * 0.55 + float2(time * 0.06, time * 0.045);
    float2 small = position * 1.3 - float2(time * 0.09, -time * 0.05);

    float here = waveHeight(large, small, pixel_size);
    float beside_x = waveHeight(large + float2(0.05, 0), small + float2(0.12, 0), pixel_size);
    float beside_z = waveHeight(large + float2(0, 0.05), small + float2(0, 0.12), pixel_size);
    return normalize(float3((here - beside_x) * 0.9 * strength, up, (here - beside_z) * 0.9 * strength));
}

float4 waterColor(LandPoint input, Kind kind, float3 flat_normal, bool is_level, float3 in_land, float3 to_eye, float far) {
    float pixel_size = far * 0.002;
    float3 normal = flat_normal;
    if (is_level) normal = waveNormal(in_land.xz, flat_normal.y, pixel_size, far);

    // Look down through it: the deeper, the more colour. 0.75 is how much light bends from air into water.
    float3 down = refract(-to_eye, normal, 0.75);
    Hit ground = nothingWithin(14);
    Ray ray = { input.world + down * 0.02, down };
    traceWorld(ray, ground);
    float depth_color = 1 - exp(-ground.far * 0.42);
    float mirror_share = 0.02 + 0.98 * grazing(normal, to_eye);
    float3 light = bounced(input.world, float3(0, 1, 0)) + frame.sun_light * 0.35 * sunlit(input.world, flat_normal, input.place.xy);

    float3 mirror = reflect(-to_eye, normal);
    mirror.y = max(mirror.y, 0.02);
    float3 shown = mirrored(input.world + normal * 0.02, normalize(mirror))
        + 6 * shine(normal, to_eye, frame.sun_direction, 0.12, float3(0.02)) * frame.sun_light * saturate(dot(normal, frame.sun_direction));

    // Foam where it gets shallow.
    float foam = saturate(1 - ground.far * 1.6) * smoothstep(0.45, 0.7, softNoise(in_land.xz * 3 + frame.time * 0.15, pixel_size * 3));
    float3 color = lerp(kind.color * light, shown, mirror_share) + foam * light * 0.35;
    float cover = lerp(depth_color * 0.92, 1, mirror_share);
    return float4(hazy(color, -to_eye, far), saturate(cover + foam * 0.5));
}

/// Glass mirrors a little, and has a rim that nothing shines through.
float4 glassColor(LandPoint input, Kind kind, float3 normal, float2 uv, float3 to_eye, float far) {
    float2 to_edge = 0.5 - abs(frac(uv) - 0.5);
    float rim = 1 - smoothstep(0.03, 0.05, min(to_edge.x, to_edge.y));
    float mirror_share = 0.05 + 0.95 * grazing(normal, to_eye);

    float3 shown = mirrored(input.world + normal * 0.02, reflect(-to_eye, normal));
    float3 color = lerp(kind.color * bounced(input.world, normal), shown, saturate(mirror_share * 1.5));

    float3 sun = frame.sun_light * saturate(dot(normal, frame.sun_direction)) * sunlit(input.world, normal, input.place.xy);
    color = lerp(color, kind.color * 0.6 * (bounced(input.world, normal) + sun), rim);
    return float4(hazy(color, -to_eye, far), lerp(saturate(0.25 + mirror_share), 1, rim));
}

[shader("fragment")]
float4 landClearPixel(LandPoint input) : SV_Target {
    Face face = land.faces[input.which];
    Kind kind = kindOf(face);
    uint side = sideOf(face) == sea_side ? top_side : sideOf(face);
    uint axis = side / 2;
    float3 normal = sideNormal(side);

    float3 to_eye = frame.eye - input.world;
    float3 in_land = input.world - landCorner(land);
    float far = length(to_eye);
    to_eye /= far;
    if (kind.surface == water) return waterColor(input, kind, normal, axis == 1, in_land, to_eye, far);

    float2 uv = axis == 0 ? in_land.zy : axis == 1 ? in_land.xz : in_land.xy;
    return glassColor(input, kind, normal, uv, to_eye, far);
}
