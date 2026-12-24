// The map, with materials made from noise.

struct MeshPoint {
    precise float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    nointerpolation uint material : MATERIAL;
};

[shader("vertex")]
MeshPoint meshVertex(uint vertex : SV_VertexID, uint material : SV_VulkanInstanceID) {
    Vertex corner = frame.vertices[vertex];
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
    return mul(frame.sun, float4(frame.vertices[vertex].position, 1));
}

/// 1 inside a rectangle that is repeated everywhere, falling to 0 at its joints.
float joints(float2 position, float width, float pixel_size) {
    float2 to_joint = 0.5 - abs(frac(position) - 0.5);
    float inside = smoothstep(width * 0.4, width + pixel_size, min(to_joint.x, to_joint.y));
    return lerp(inside, 1 - width * 2, saturate(pixel_size * 3));
}

/// Counts in bricks. Every second row is moved by half a brick.
float2 inBricks(float2 uv) {
    float2 position = uv * float2(4, 12);
    position.x += floor(position.y) % 2 * 0.5;
    return position;
}

/// What a surface is like at one point. `height` in metres makes the small bumps.
struct Surface {
    float3 color;
    float rough;
    float metal;
    float height;
};

/// Where a surface is looked at, and what every material needs there.
struct Spot {
    float3 tint;
    uint kind;
    float2 uv;
    float pixel_size;
    float big_noise;
    float fine_noise;
};

/// Old plaster, fallen off in places so the bricks show.
void makePlaster(Spot spot, inout Surface surface) {
    float patches = softNoise(spot.uv * 0.7 + 40, spot.pixel_size * 0.7);
    float gone = smoothstep(0.60, 0.63, patches + (spot.fine_noise - 0.5) * 0.12);

    float2 position = inBricks(spot.uv);
    float inside = joints(position, 0.07, spot.pixel_size * 8);
    float3 brick_color = float3(0.42, 0.21, 0.15) * (0.7 + 0.6 * hash(float3(floor(position), 1)));
    float3 bricks = lerp(float3(0.36, 0.33, 0.29), brick_color, inside);

    surface.color = lerp(spot.tint * (0.72 + 0.5 * spot.big_noise) * (0.92 + 0.16 * spot.fine_noise), bricks, gone);
    surface.height = lerp(0.012 + spot.fine_noise * 0.003, inside * 0.005, gone);
}

void makeBrick(Spot spot, inout Surface surface) {
    float2 position = inBricks(spot.uv);
    float inside = joints(position, 0.07, spot.pixel_size * 8);
    float3 brick_color = spot.tint * (0.6 + 0.7 * hash(float3(floor(position), 1)));

    surface.color = lerp(float3(0.42, 0.40, 0.36), brick_color, inside) * (0.75 + 0.5 * spot.big_noise);
    surface.height = inside * 0.008 + spot.fine_noise * 0.002;
}

/// Cast in panels, with rain marks running down.
void makeConcrete(Spot spot, inout Surface surface) {
    float inside = joints(spot.uv / float2(2.4, 1.2), 0.006, spot.pixel_size);
    float rain = softNoise(spot.uv * float2(5, 0.35), spot.pixel_size * 5);

    surface.color = spot.tint * (0.6 + 0.45 * spot.big_noise + 0.25 * rain) * (0.9 + 0.2 * spot.fine_noise) * lerp(0.6, 1, inside);
    surface.height = inside * 0.004 + spot.fine_noise * 0.0025;
    surface.rough = 0.8;
}

/// A frame of thicker boards and a diagonal one.
void addCrateFrame(Spot spot, inout Surface surface) {
    float2 on_side = frac(spot.uv);
    float2 to_edge = 0.5 - abs(on_side - 0.5);
    float edge = step(min(to_edge.x, to_edge.y), 0.1);
    float diagonal = step(abs(on_side.x - on_side.y), 0.07);
    if (edge + diagonal > 0) {
        surface.color = spot.tint * (0.85 + 0.4 * (softNoise(spot.uv * float2(12, 12), spot.pixel_size * 12) - 0.5));
        surface.height += 0.02;
    }
}

void makeWood(Spot spot, inout Surface surface) {
    float2 position = spot.kind == planks ? spot.uv * float2(1, 6) : spot.uv * float2(1, 5);
    float plank = floor(position.y);
    float inside = joints(float2(0.5, position.y), 0.03, spot.pixel_size * 6);
    float grain = softNoise(float2(spot.uv.x * 2.5 + plank * 7.3, position.y * 5), spot.pixel_size * 25);

    surface.color = spot.tint * (0.65 + 0.35 * hash(float3(plank, 4, 2)) + 0.5 * (grain - 0.35)) * lerp(0.35, 1, inside);
    surface.height = inside * 0.005 + grain * 0.002;
    surface.rough = 0.65 + 0.2 * grain;
    if (spot.kind == crate) addCrateFrame(spot, surface);
}

void makeMetal(Spot spot, inout Surface surface) {
    float rust = smoothstep(0.50, 0.72, softNoise(spot.uv * 1.6 + 9, spot.pixel_size * 1.6) + 0.25 * (spot.fine_noise - 0.5));
    float3 rust_color = float3(0.30, 0.13, 0.06) * (0.6 + 0.8 * spot.fine_noise);

    surface.color = lerp(spot.tint * (0.85 + 0.3 * spot.fine_noise), rust_color, rust);
    surface.metal = spot.kind == metal ? 0.75 * (1 - rust) : 0;
    surface.rough = lerp(0.42, 0.92, rust);
    surface.height = rust * 0.002 * spot.fine_noise;
    // Hoops around a barrel.
    if (spot.kind == barrel) surface.height += 0.01 * smoothstep(0.03, 0.0, abs(frac(spot.uv.y * 3) - 0.5));
}

void makeGround(Spot spot, inout Surface surface) {
    float stones = softNoise(spot.uv * 14, spot.pixel_size * 14);
    float wet = smoothstep(0.56, 0.68, softNoise(spot.uv * 0.22 + 5, spot.pixel_size * 0.22));

    surface.color = spot.tint * (0.55 + 0.35 * spot.big_noise + 0.55 * stones) * lerp(1, 0.55, wet);
    surface.rough = lerp(0.95, 0.35, wet);
    surface.height = stones * (spot.kind == gravel ? 0.022 : 0.01) * (1 - 0.8 * wet);
}

/// Ripples from the wind, bent by larger dunes.
void makeSand(Spot spot, inout Surface surface) {
    float wave = sin((spot.uv.x * 1.3 + spot.uv.y * 0.5 + spot.big_noise * 5) * 14) * 0.5 + 0.5;
    // Ripples too small for this pixel are left out.
    float visible = saturate(1.2 - spot.pixel_size * 9);

    surface.color = spot.tint * (0.80 + 0.28 * spot.big_noise + 0.12 * spot.fine_noise) * (0.94 + 0.10 * wave * visible);
    surface.height = (wave * 0.010 + spot.fine_noise * 0.004) * visible;
    surface.rough = 0.95;
}

/// Layers laid down one on another, some softer than others.
void makeRock(Spot spot, inout Surface surface) {
    float bend = softNoise(spot.uv * 0.12 + 3, spot.pixel_size * 0.12);
    float layer = spot.uv.y * 1.35 + bend * 2.4;
    float band = softNoise(float2(layer * 1.1, floor(layer) * 0.37), spot.pixel_size * 1.3);
    float crack = softNoise(spot.uv * float2(2.2, 6.5) + 21, spot.pixel_size * 6.5);

    surface.color = spot.tint * lerp(0.62, 1.30, band) * (0.78 + 0.45 * crack) * lerp(float3(1), float3(1.10, 0.96, 0.84), band);
    surface.height = band * 0.030 + smoothstep(0.30, 0.55, crack) * 0.020 + spot.fine_noise * 0.004;
    surface.rough = 0.88;
}

void makeGrass(Spot spot, inout Surface surface) {
    float blades = softNoise(spot.uv * float2(26, 19) + spot.big_noise * 3, spot.pixel_size * 26);

    surface.color = lerp(spot.tint * 0.55, spot.tint * float3(1.45, 1.30, 1.0), blades) * (0.7 + 0.6 * spot.big_noise);
    // Dry patches.
    surface.color = lerp(surface.color, float3(0.46, 0.38, 0.17), smoothstep(0.55, 0.75, spot.big_noise) * 0.5);
    surface.height = blades * 0.022;
    surface.rough = 0.9;
}

/// A palm trunk: rings of old leaf stumps.
void makeBark(Spot spot, inout Surface surface) {
    float ring = frac(spot.uv.y * 3.5 + 0.12 * sin(spot.uv.x * 9));
    float rip = softNoise(spot.uv * float2(24, 3), spot.pixel_size * 24);

    surface.color = spot.tint * (0.55 + 0.6 * smoothstep(0, 0.5, ring)) * (0.7 + 0.6 * rip);
    surface.height = ring * 0.03 + rip * 0.008;
    surface.rough = 0.92;
}

void makeLeaves(Spot spot, inout Surface surface) {
    float leaf = softNoise(spot.uv * float2(5, 30) + spot.big_noise * 2, spot.pixel_size * 30);

    surface.color = spot.tint * (0.45 + 1.25 * leaf) * (0.8 + 0.4 * spot.big_noise);
    surface.height = leaf * 0.03;
    surface.rough = 0.6;
}

void makeFence(inout Surface surface) {
    surface.metal = 0.8;
    surface.rough = 0.45;
}

void makeTiles(Spot spot, inout Surface surface) {
    float inside = joints(spot.uv * 4, 0.03, spot.pixel_size * 4);

    surface.color = lerp(float3(0.3), spot.tint, inside);
    surface.rough = 0.3;
    surface.height = inside * 0.003;
}

/// All materials are made here from numbers, so they need no picture files and stay sharp up close.
Surface surfaceOf(Material material, float2 uv, float pixel_size) {
    Surface surface = { material.tint, 0.85, 0, 0 };
    float big_noise = softNoise(uv * 0.45, pixel_size * 0.45);
    float fine_noise = softNoise(uv * 9, pixel_size * 9);
    Spot spot = { material.tint, material.kind, uv, pixel_size, big_noise, fine_noise };

    switch (material.kind) {
    case plaster: makePlaster(spot, surface); break;
    case brick: makeBrick(spot, surface); break;
    case concrete: makeConcrete(spot, surface); break;
    case planks: case door: case crate: makeWood(spot, surface); break;
    case metal: case barrel: makeMetal(spot, surface); break;
    case gravel: case soil: makeGround(spot, surface); break;
    case sand: makeSand(spot, surface); break;
    case rock: makeRock(spot, surface); break;
    case grass: makeGrass(spot, surface); break;
    case bark: makeBark(spot, surface); break;
    case leaves: makeLeaves(spot, surface); break;
    case fence: makeFence(surface); break;
    default: makeTiles(spot, surface);
    }
    return surface;
}

/// Tilts the normal by how the height changes across neighbouring pixels.
float3 bumped(float3 world, float3 normal, float height) {
    float3 world_dx = ddx(world);
    float3 world_dy = ddy(world);
    float3 across_y = cross(world_dy, normal);
    float3 across_x = cross(normal, world_dx);
    float determinant = dot(world_dx, across_y);
    float3 slope = sign(determinant) * (ddx(height) * across_y + ddy(height) * across_x);
    // However near the eye is, a joint never tilts more than about 35 degrees.
    slope *= min(1, 0.7 * abs(determinant) / max(length(slope), 1e-12));
    return normalize(abs(determinant) * normal - slope);
}

/// Everything mirrors more when seen from the side (Schlick): 0 from straight ahead, 1 along the surface.
float grazing(float3 normal, float3 to_eye) {
    return pow(1 - saturate(dot(normal, to_eye)), 5);
}

/// Shiny reflection of one light, the way most engines do it (GGX). `straight` is what is mirrored from straight ahead.
float3 shine(float3 normal, float3 to_eye, float3 to_light, float rough, float3 straight) {
    float3 halfway = normalize(to_eye + to_light);
    float alpha = rough * rough;
    float normal_halfway = saturate(dot(normal, halfway));
    float normal_light = saturate(dot(normal, to_light));
    float normal_eye = max(dot(normal, to_eye), 1e-3);

    float spread = normal_halfway * normal_halfway * (alpha * alpha - 1) + 1;
    float shadowing = alpha * 0.5;
    float3 mirror_share = straight + (1 - straight) * grazing(halfway, to_eye);
    return mirror_share * (alpha * alpha / (3.14159 * spread * spread)) * 0.25
        / ((normal_light * (1 - shadowing) + shadowing) * (normal_eye * (1 - shadowing) + shadowing));
}

/// All light on a surface. `flat_normal` is the real side, `normal` the one with bumps, and `open` how little is in the
/// way of the sky.
float3 lit(float3 world, float3 flat_normal, float3 normal, float3 to_eye, Surface surface, float2 pixel, float open) {
    float3 straight = lerp(float3(0.04), surface.color, surface.metal);
    float3 body = surface.color * (1 - surface.metal);

    float3 color = 0;
    float light = saturate(dot(normal, frame.sun_direction));
    if (light > 0 && dot(flat_normal, frame.sun_direction) > 0) {
        float3 shining = 3.14159 * shine(normal, to_eye, frame.sun_direction, surface.rough, straight);
        color += (body + shining) * frame.sun_light * light * sunlit(world, flat_normal, pixel);
    }
    color += body * lamplight(world, normal);

    // Around corners and inside joints less light arrives.
    float3 arriving = bounced(world, normal);
    color += body * arriving * open;

    float3 mirror = reflect(-to_eye, normal);
    float3 mirror_share = straight + (1 - straight) * grazing(normal, to_eye) * (1 - surface.rough);
    color += mirror_share * lerp(bounced(world, mirror), arriving, surface.rough) * (1 - 0.6 * surface.rough) * open;
    return color;
}

/// Holes between the wires of a fence.
bool isFenceHole(float2 uv) {
    float2 to_wire = abs(frac(float2(uv.x + uv.y, uv.x - uv.y) * 12) - 0.5);
    return max(to_wire.x, to_wire.y) < 0.42;
}

[shader("fragment")]
float4 meshPixel(MeshPoint input) : SV_Target {
    Material material = frame.materials[input.material];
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
