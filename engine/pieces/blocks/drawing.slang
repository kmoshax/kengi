// A world of blocks. Its water is drawn by whoever knows the waves.
import noise;
import blocks.rays;
import materials;
import mirror;
import world;

static Land land = readLand();

/// Sides go by twos along x, y and z: first the one that looks ahead, then the one that looks back.
uint sideOf(Face face) {
    return side(face);
}

Kind kindOf(Face face) {
    return land.kinds[kind(face)];
}

/// It is part of a far column, and shows what lies on top of that.
bool showsCover(Face face) {
    return kind(face) == 0;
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

/// The columns or blocks that a face covers, along the two axes of its side.
struct Extent {
    uint across;
    uint along;
    /// How many it covers, and how many metres each of them is long.
    float2 count;
    float2 unit;
    /// The lowest corner, in metres.
    float2 low;
};

/// The lowest corner of the first block of a face.
float3 cornerOf(Face face, Part part) {
    int2 column = int2(x(face), z(face)) << part.level;
    return float3(part.corner.x + column.x, y(face), part.corner.y + column.y);
}

Extent extentOf(Face face, Part part) {
    uint axis = sideOf(face) / 2;
    float2 wide_high = float2(more_wide(face), more_high(face)) + 1;
    float width = float(1u << part.level);

    Extent extent;
    extent.across = (axis + 1) % 3;
    extent.along = (axis + 2) % 3;
    extent.count = axis == 0 ? wide_high.yx : wide_high;
    extent.unit = axis == 0 ? float2(1, width) : axis == 1 ? float2(width) : float2(width, 1);
    float3 corner = cornerOf(face, part);
    extent.low = float2(corner[extent.across], corner[extent.along]);
    return extent;
}

/// Faces of different lengths meet at their edges. Each is a quarter of a pixel larger than it should be, so nothing shines through,
/// but never higher, or it would stick out of the ground.
static const float larger = 0.0003;

float3 landPoint(uint vertex, uint number, out float3 normal) {
    Face face = land.faces[vertex / 6];
    Part part = land.parts[number];
    Extent extent = extentOf(face, part);
    uint axis = sideOf(face) / 2;
    bool looks_ahead = sideOf(face) % 2 == 0;
    float thick = axis == 1 ? 1 : float(1u << part.level);
    float2 corner = land_quad[vertex % 6];
    normal = sideNormal(sideOf(face));

    float3 position = cornerOf(face, part);
    position[axis] += looks_ahead ? thick : 0;
    float2 on_side = extent.low + corner * extent.count * extent.unit;
    position[extent.across] = on_side.x;
    position[extent.along] = on_side.y;

    float2 outward = (corner * 2 - 1) * larger * length(frame.eye - position);
    float3 grown = position;
    grown[extent.across] += outward.x;
    grown[extent.along] += outward.y;
    grown.y = min(grown.y, position.y);
    return grown;
}

struct LandPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    nointerpolation uint which : WHICH;
    nointerpolation uint part : PART;
};

[shader("vertex")]
LandPoint landVertex(uint vertex : SV_VulkanVertexID, uint number : SV_VulkanInstanceID) {
    LandPoint output;
    float3 normal;
    output.world = landPoint(vertex, number, normal);
    output.which = vertex / 6;
    output.part = number;
    // Sides that look away are never seen, so they shrink to nothing.
    output.place = dot(frame.eye - output.world, normal) > 0 ? mul(frame.view, float4(output.world, 1)) : float4(0);
    return output;
}

[shader("vertex")]
float4 landShadowVertex(uint vertex : SV_VulkanVertexID, uint number : SV_VulkanInstanceID) : SV_Position {
    float3 normal;
    float3 position = landPoint(vertex, number, normal);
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

/// Edges that stick out are worn round, so they catch the light. `from_low` and `from_high` are the metres to the edges.
float3 wornRound(float3 normal, Face face, Extent extent, float2 from_low, float2 from_high, float2 uv, float pixel_size) {
    float width = 0.055 + 0.05 * softNoise(uv * 2, pixel_size * 2);
    uint edges = round(face);
    if ((edges & 1) != 0) normal[extent.across] -= pow(saturate(1 - from_low.x / width), 2);
    if ((edges & 2) != 0) normal[extent.across] += pow(saturate(1 - from_high.x / width), 2);
    if ((edges & 4) != 0) normal[extent.along] -= pow(saturate(1 - from_low.y / width), 2);
    if ((edges & 8) != 0) normal[extent.along] += pow(saturate(1 - from_high.y / width), 2);
    return normalize(normal);
}

/// Far parts know nothing of what is in the way of the sky.
static const float far_openness = 0.9;

/// How little is in the way of the sky, between the four corners of the side. Far away it is the same everywhere.
float openness(Face face, float2 on_side, float far) {
    uint bits = corners(face);
    float4 open = float4(bits & 3, bits >> 2 & 3, bits >> 4 & 3, bits >> 6 & 3) / 3;
    float here = lerp(lerp(open.x, open.y, on_side.x), lerp(open.z, open.w, on_side.x), on_side.y);
    return lerp(here, far_openness, smoothstep(60, 170, far));
}

/// Which column of its part a point on a face belongs to.
int2 columnAt(float3 world, float3 flat_normal, Part part) {
    int2 block = int2(floor(world.xz - flat_normal.xz * 0.5));
    return clamp((block - part.corner) >> part.level, 0, 31);
}

/// Where the land in a far column faces, from its stairs to the slope that they are seen as from farther away.
float3 facingOf(Cover cover, float3 flat_normal, float smooth) {
    float2 aside = unpackSnorm2x16ToFloat(cover.facing);
    float3 facing = float3(aside.x, sqrt(saturate(1 - dot(aside, aside))), aside.y);
    return normalize(lerp(flat_normal, facing, smooth));
}

/// The top of a far column, and the side of a step on a slope of them. The farther away, the less it looks like stairs: they are lit
/// as one slope, and no step throws its shadow on the next one.
float4 farPixel(LandPoint input, float3 flat_normal, float3 to_eye, float far) {
    Part part = land.parts[input.part];
    Cover cover = coverAt(land, part, columnAt(input.world, flat_normal, part));
    float smooth = smoothstep(120, 600, far);
    float3 normal = facingOf(cover, flat_normal, smooth);
    float3 above_stairs = input.world + normal * smooth * float(1u << part.level);

    Surface surface = {};
    surface.color = colorFromAbove(land, cover);
    surface.rough = 1;
    float open = lerp(0.35, 1, far_openness);
    return float4(hazy(lit(above_stairs, normal, normal, to_eye, surface, input.place.xy, open), -to_eye, far), 1);
}

/// The side of a block of something real.
float4 scannedSide(LandPoint input, Face face, Material material, Extent extent, float2 from_low, float2 uv, float pixel_size) {
    float3 flat_normal = sideNormal(sideOf(face));
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float2 size = extent.count * extent.unit;
    Look look = materialAt(material, placeHere(input.world, flat_normal));
    float3 worn = wornRound(flat_normal, face, extent, from_low, size - from_low, uv, pixel_size);
    float3 normal = normalize(look.normal + worn - flat_normal);
    float open = lerp(0.35, 1, openness(face, from_low / size, far)) * look.shade;
    return float4(hazy(lit(input.world, flat_normal, normal, to_eye, look.surface, input.place.xy, open), -to_eye, far), 1);
}

[shader("fragment")]
float4 landPixel(LandPoint input) : SV_Target {
    Face face = land.faces[input.which];
    Kind kind = kindOf(face);
    uint axis = sideOf(face) / 2;
    Extent extent = extentOf(face, land.parts[input.part]);
    float3 flat_normal = sideNormal(sideOf(face));

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    if (showsCover(face)) return farPixel(input, flat_normal, to_eye, far);

    float2 size = extent.count * extent.unit;
    float2 from_low = clamp(float2(input.world[extent.across], input.world[extent.along]) - extent.low, 0, size);
    float2 uv = axis == 0 ? input.world.zy : axis == 1 ? input.world.xz : input.world.xy;
    float pixel_size = max(length(ddx(uv)), length(ddy(uv)));
    if (kind.glow > 0) return float4(hazy(lampColor(kind, frac(from_low / extent.unit), pixel_size), -to_eye, far), 1);

    Material material = { kind.color, kind.surface };
    if (isScan(kind.surface)) return scannedSide(input, face, material, extent, from_low, uv, pixel_size);
    Surface surface = surfaceOf(material, uv, pixel_size);
    if (kind.surface == grass && axis != 1) showSoilBelowGrass(input.world.y, uv, pixel_size, surface);
    // Edges narrower than a pixel would glitter.
    surface.rough = lerp(surface.rough, 1, smoothstep(60, 170, far));

    float3 normal = lerp(bumped(input.world, flat_normal, surface.height), flat_normal, saturate(far / 45));
    normal = wornRound(normal, face, extent, from_low, size - from_low, uv, pixel_size);
    float open = lerp(0.35, 1, openness(face, from_low / size, far));
    return float4(hazy(lit(input.world, flat_normal, normal, to_eye, surface, input.place.xy, open), -to_eye, far), 1);
}

/// A part that appears or disappears has holes, more and more or fewer and fewer.
[shader("fragment")]
float4 landDissolvingPixel(LandPoint input) : SV_Target {
    float threshold = frac(52.9829189 * frac(dot(floor(input.place.xy), float2(0.06711056, 0.00583715))));
    if (land.parts[input.part].amount <= threshold) discard;
    return landPixel(input);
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
    uint axis = sideOf(face) / 2;
    float3 normal = sideNormal(sideOf(face));

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    float2 uv = axis == 0 ? input.world.zy : axis == 1 ? input.world.xz : input.world.xy;
    return glassColor(input, kind, normal, uv, to_eye, far);
}
