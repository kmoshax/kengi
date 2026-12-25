// Characters. Whatever says what it is made of looks like the real thing, and all else is drawn the way the MToon description says.
import film;
import mirror;
import moving;
import picture;
import people.cloth;
import people.eye;
import people.hair;
import people.mouth;
import people.skin;
import people.sparks;
import seeing;

/// How much of the sun's light a character takes, and how much of that is left in the shade that was painted for it.
static const float toon_sun = 0.5;
static const float shaded_sun = 0.4;
/// So far aside, in metres, nothing of the body itself is in the way of the sun any more.
static const float beside_body = 0.45;

struct DollPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    float2 uv : UV;
    nointerpolation uint whose : WHOSE;
};

DollPoint dollPoint(uint which) {
    Posed point = posed(which, own_joint);
    DollPoint output = { toScreen(point.world), point.world, point.before, point.normal, point.from.uv, whose };
    return output;
}

[shader("vertex")]
DollPoint dollVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    return dollPoint(vertex);
}

[shader("vertex")]
float4 dollShadowVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) : SV_Position {
    find(instance);
    return inShadowMap(posed(vertex, own_joint).world);
}

/// Reads one of the character's pictures, or gives `without` if the material has none.
float4 sampled(int map, float2 uv, float4 without) {
    return map < 0 ? without : pictures[NonUniformResourceIndex(cast.picture + map)].Sample(tiled, uv);
}

/// The body again, a little thicker. Only its back sides are seen, as a line around the character.
[shader("vertex")]
DollPoint dollLineVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    static const uint same_width_on_screen = 2;
    find(instance);

    Toon toon = cast.toons[toon_index];
    DollPoint output = dollPoint(vertex);
    float width = toon.outline_width;
    float far = length(output.world - frame.eye);
    if (toon.width_map >= 0) {
        float2 uv = output.uv * toon.uv.zw + toon.uv.xy;
        width *= pictures[NonUniformResourceIndex(cast.picture + toon.width_map)].SampleLevel(tiled, uv, 0).g;
    }

    // The other mode gets thinner far away, but never thicker up close.
    if (line(toon) == same_width_on_screen) width *= 2 * frame.tan_y * far;
    else width *= saturate(6 / max(far, 0.01));

    output.world += output.normal * width;
    output.before += output.normal * width;
    output.place = toScreen(output.world);
    return output;
}

/// Places a picture on the body, and slides and turns it if the material is animated.
float2 animated(Toon toon, float2 uv) {
    uv = uv * toon.uv.zw + toon.uv.xy;
    if (any(toon.scroll != 0)) {
        float mask = sampled(toon.scroll_map, uv, float4(1)).b;
        float angle = toon.scroll.z * frame.time * mask;
        uv += toon.scroll.xy * frame.time * mask;
        uv -= 0.5;
        uv = float2(cos(angle) * uv.x - sin(angle) * uv.y, sin(angle) * uv.x + cos(angle) * uv.y) + 0.5;
    }
    return uv;
}

/// Bends the normal with a normal map, without needing stored tangents.
float3 bentNormal(float3 normal, float3 world, float2 uv, float3 from_map) {
    float3 world_dx = ddx(world);
    float3 world_dy = ddy(world);
    float2 uv_dx = ddx(uv);
    float2 uv_dy = ddy(uv);

    float3 across_y = cross(world_dy, normal);
    float3 across_x = cross(normal, world_dx);
    float3 tangent = across_y * uv_dx.x + across_x * uv_dy.x;
    float3 bitangent = across_y * uv_dx.y + across_x * uv_dy.y;
    float size = max(dot(tangent, tangent), dot(bitangent, bitangent));
    if (size < 1e-20) return normal;

    float scale = 1 / sqrt(size);
    // Pictures count downward, so green points the other way.
    return normalize(tangent * scale * from_map.x - bitangent * scale * from_map.y + normal * from_map.z);
}

/// From 0 in the shade to 1 in the light, with an edge as sharp as the material wants.
float toonLight(Toon toon, float3 normal, float2 uv) {
    float facing = dot(normal, frame.sun_direction) + toon.shift;
    if (toon.shift_map >= 0) facing += sampled(toon.shift_map, uv, float4(0)).r * toon.shift_scale;
    float edge = max(1 - toon.toony, 0.02);
    return saturate((facing + edge) / (2 * edge));
}

/// A place on the way to the sun that the body itself does not shade.
float3 besideBody(float3 world) {
    return world + frame.sun_direction * (beside_body / max(length(frame.sun_direction.xz), 0.25));
}

/// Light around the edge of the body, and a picture of a shining ball (matcap) laid over it.
float3 toonRim(Toon toon, float3 normal, float3 to_eye) {
    float3 rim = 0;
    if (toon.matcap_map >= 0) {
        float3 right = normalize(float3(to_eye.z, 0, -to_eye.x));
        float3 up = cross(to_eye, right);
        float2 on_ball = float2(dot(right, normal), -dot(up, normal)) * 0.495 + 0.5;
        rim = toon.matcap * pictures[NonUniformResourceIndex(cast.picture + toon.matcap_map)].Sample(smooth, on_ball).rgb;
    }
    rim += pow(saturate(1 - dot(normal, to_eye) + toon.rim_lift), max(toon.rim_power, 1e-5)) * toon.rim;
    return rim;
}

/// `light` of a body that was at `before` in the last picture.
Shining sentByBody(float3 light, float3 world, float3 before, float3 normal, float2 pixel) {
    world = placeInLight(world);
    float facing = saturate(dot(normal, frame.sun_direction));
    float sun = facing > 0 ? facing * brightness(frame.sun_light) * sunlit(world, normal, pixel) : 0;
    float around = brightness(bounced(world, normal));
    return sending(light, normal, around / max(around + sun, 1e-6), movedFrom(before, world));
}

float4 toonColor(DollPoint input, bool front) {
    Toon toon = cast.toons[toon_index];
    float2 uv = animated(toon, input.uv);
    float4 base = toon.base * sampled(toon.base_map, uv, float4(1));
    if (see(toon) == cut_out && base.a < toon.cutoff) discard;

    float3 flat_normal = normalize(input.normal) * (front ? 1 : -1);
    float3 normal = flat_normal;
    if (toon.normal_map >= 0) {
        float3 from_map = sampled(toon.normal_map, uv, float4(0.5, 0.5, 1, 1)).xyz * 2 - 1;
        normal = bentNormal(flat_normal, input.world, uv, float3(from_map.xy * toon.bump, max(from_map.z, 0.05)));
    }
    float3 to_eye = normalize(frame.eye - input.world);
    float3 place = placeInLight(input.world);
    float3 shade = toon.shade * sampled(toon.shade_map, uv, float4(1)).rgb;

    float light = toonLight(toon, normal, uv);
    if (light > 0) light *= sunlit(place, flat_normal, input.place.xy);
    // Whoever stands in the sun has the painted shade where it does not reach. In the shade of something else there is none of it.
    float3 sun = frame.sun_light * toon_sun;
    float in_sun = light < 1 ? sunlit(besideBody(place), frame.sun_direction, input.place.xy) : 1;
    float3 color = sun * lerp(shade * shaded_sun * in_sun, base.rgb, light);

    // What is left comes from the room, evened out so faces stay smooth.
    float3 even_light = (bounced(place, float3(0, 1, 0)) + bounced(place, float3(0, -1, 0))) * 0.5;
    float3 room_light = lerp(bounced(place, normal), even_light, toon.even);
    room_light += lamplight(place, flat_normal);
    color += lerp(shade, base.rgb, 0.35 + 0.65 * light) * room_light;

    float3 all_light = sun * light + room_light;
    float3 rim = toonRim(toon, normal, to_eye);
    color += rim * sampled(toon.rim_map, uv, float4(1)).rgb * lerp(float3(1), all_light, toon.rim_mix);
    color += toon.emissive * sampled(toon.emissive_map, uv, float4(1)).rgb;

    return float4(color, base.a);
}

[shader("fragment")]
Shining dollPixel(DollPoint input, bool front : SV_IsFrontFace) {
    find(input.whose);
    float3 normal = normalize(input.normal) * (front ? 1 : -1);
    return sentByBody(toonColor(input, front).rgb, input.world, input.before, normal, input.place.xy);
}

/// What is clear is drawn in the order of its file, so it finds out here whether its back is seen.
void leaveOutBack(bool front) {
    if (!front && both_sides(cast.toons[toon_index]) == 0) discard;
}

[shader("fragment")]
float4 dollClearPixel(DollPoint input, bool front : SV_IsFrontFace) : SV_Target {
    find(input.whose);
    leaveOutBack(front);
    float4 color = toonColor(input, front);
    float3 from_eye = input.world - frame.eye;
    float far = length(from_eye);
    return float4(hazy(color.rgb, from_eye / far, far), color.a);
}

[shader("fragment")]
Shining dollLinePixel(DollPoint input) {
    find(input.whose);
    Toon toon = cast.toons[toon_index];
    if (see(toon) == cut_out && toon.base.a * sampled(toon.base_map, animated(toon, input.uv), float4(1)).a < toon.cutoff) discard;

    float3 normal = normalize(input.normal);
    float3 place = placeInLight(input.world);
    float3 light = bounced(place, normal)
        + frame.sun_light * toon_sun * saturate(dot(normal, frame.sun_direction)) * sunlit(place, normal, input.place.xy);
    return sentByBody(toon.outline * lerp(float3(1), light, toon.outline_mix), input.world, input.before, normal, input.place.xy);
}

struct WetPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float2 uv : UV;
    float2 on_eye : ON_EYE;
    nointerpolation uint material : MATERIAL;
    nointerpolation uint whose : WHOSE;
};

/// The eye again, a hair in front of itself, and round.
[shader("vertex")]
WetPoint wetVertex(uint corner : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    Wet wet = cast.wet[corner];
    Posed eye = posed(wet.point, wet.first_joint);

    WetPoint output;
    output.world = eye.world + normalize(frame.eye - eye.world) * 0.0002;
    output.place = toScreen(output.world);
    output.normal = turned(eye.bone, wet.normal);
    output.uv = eye.from.uv;
    output.on_eye = wet.place;
    output.material = wet.material;
    output.whose = whose;
    return output;
}

/// What an eye mirrors and gathers. It is laid over the eye that is drawn already.
[shader("fragment")]
float4 wetPixel(WetPoint input) : SV_Target {
    find(input.whose);
    Toon toon = cast.toons[input.material];
    float4 base = toon.base * sampled(toon.base_map, animated(toon, input.uv), float4(1));
    if (see(toon) == cut_out && base.a < toon.cutoff) discard;

    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    float3 normal = normalize(input.normal);
    float3 mirror = reflect(-to_eye, normal);

    // As much as water mirrors, so that the colours of the eye stay deep.
    float share = 0.025 + 0.975 * pow(1 - saturate(dot(normal, to_eye)), 5);
    // The upper lid and its lashes hang over the top.
    share *= smoothstep(1.0, 0.5, input.on_eye.y);
    // Nobody sees it from far away, so it fades before it is left out.
    static const float reach = 3.6;
    float near = smoothstep(reach, reach * 0.6, far * frame.tan_y);

    float3 added = sparks(input.world, normal, mirror, input.place.xy)
        + base.rgb * 0.35 * gathered(input.world, normal, input.on_eye, input.place.xy);
    share = max(share, 0.01);
    float3 seen = mirrored(input.world + normal * 0.01, mirror) + added / share;
    return float4(hazy(seen, -to_eye, far), share * near);
}

[shader("vertex")]
ClothPoint clothVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    return clothPoint(vertex);
}

[shader("fragment")]
Told clothPixel(ClothPoint input, bool front : SV_IsFrontFace) {
    find(input.whose);
    return told(clothSeen(input, front));
}

[shader("vertex")]
FleshPoint fleshVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    return fleshPoint(vertex);
}

[shader("fragment")]
Shining skinPixel(FleshPoint input) {
    find(input.whose);
    return sentByBody(skinLight(input), input.world, input.before, normalize(input.normal), input.place.xy);
}

[shader("fragment")]
Shining gumsPixel(FleshPoint input) {
    find(input.whose);
    return sentByBody(gumsLight(input), input.world, input.before, normalize(input.normal), input.place.xy);
}

[shader("fragment")]
Shining teethPixel(FleshPoint input) {
    find(input.whose);
    return sentByBody(teethLight(input), input.world, input.before, normalize(input.normal), input.place.xy);
}

[shader("fragment")]
float4 lidsPixel(FleshPoint input, bool front : SV_IsFrontFace) : SV_Target {
    find(input.whose);
    leaveOutBack(front);
    return lidShadeSeen(input);
}

[shader("fragment")]
float4 tearsPixel(FleshPoint input, bool front : SV_IsFrontFace) : SV_Target {
    find(input.whose);
    leaveOutBack(front);
    return tearsSeen(input);
}

[shader("vertex")]
EyePoint eyeVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    return eyePoint(vertex);
}

[shader("fragment")]
Shining eyePixel(EyePoint input) {
    find(input.whose);
    return sentByBody(eyeColor(input), input.world, input.before, normalize(input.ahead), input.place.xy);
}

[shader("vertex")]
HairPoint hairVertex(uint vertex : SV_VertexID, uint instance : SV_VulkanInstanceID) {
    find(instance);
    return hairPoint(vertex);
}

[shader("fragment")]
Clear hairPixel(HairPoint input, bool front : SV_IsFrontFace) {
    find(input.whose);
    leaveOutBack(front);
    return clearOf(hairSeen(input), movedInFront(input.before, input.place.xy));
}
