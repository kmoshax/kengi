// Grass, clover, flowers and whatever else is small and grows in great numbers. All of it is made of thin strips.
//
// A square holds the same blades from near and from far, scattered by a sequence in which any first part covers the whole square evenly (Martin
// Roberts, "The Unreasonable Effectiveness of Quasirandom Sequences", 2018). Farther away only a first part of them is drawn, and each is
// wider for it. So nothing jumps while the eye moves.
import plants.leaf;
import light;
import noise;
import plants.wind;
__exported import plants.patches;
__exported import plants.squares;
__exported import plants.strips;
__exported import materials;

/// Less than 1 while there are more blades than room for them, so that all the grass gets thinner and no part of it is missing.
float shareOfBlades() {
    return clamp(asfloat(plants.sown[blades_share]), 0.1, 1);
}

/// How many of the blades of a whole square are drawn at this distance. More are needed where they stand up against what lies behind a hill.
float bladesAt(float far, float ridge) {
    // Up to there a blade is wider than a pixel.
    static const float thinning = 4;
    float usual = min(1, thinning / max(far, 0.01)) / (1 + far / 30);
    return plants.dense * square * square * usual * lerp(1, 3, ridge * smoothstep(10, 40, far)) * shareOfBlades();
}

/// 1 where the ground ends for the eye, because it falls away behind that place.
float ridgeAt(float3 place) {
    static const float behind = 5;
    float2 way = place.xz - frame.eye.xz;
    float far = max(length(way), 0.1);
    float rises = (place.y - frame.eye.y) / far;
    float rises_behind = (groundAt(place.xz + way / far * behind).height - frame.eye.y) / (far + behind);
    return smoothstep(-0.001, 0.004, rises - rises_behind);
}

/// 1 where blades are as high as they grow, and 0 where the last ones end.
float heightAt(float far, float ridge) {
    return smoothstep(1, lerp(0.6, 0.92, ridge), far / frame.blades_end);
}

/// Four blades in a row belong together where leaves and flowers grow: these are how many stand on one stem.
static const uint family = 4;

/// The place of a blade, from its number in the square.
float2 bladePlace(int2 at, uint index) {
    float2 first = uneven(uint3(at, 5)).xy;
    return (at + frac(first + (index + 1) * float2(0.7548776662, 0.5698402910))) * square;
}

/// Grass stands in tufts: where the middle of one is, and three numbers of its own.
struct Tuft {
    float2 middle;
    float3 own;
};

/// Tufts reach into each other. `own` is two numbers of a blade from 0 to 1.
Tuft tuftAt(float2 place, float2 own) {
    static const float wide = 0.36;
    int2 cell = int2(floor(place / wide + (own - 0.5) * 0.9));
    float3 of_tuft = uneven(uint3(cell, 77));
    return { (cell + of_tuft.xy) * wide, frac(of_tuft * 31.7 + 0.2) };
}

/// A blade before the wind bends it.
struct Sprout {
    uint herb;
    float3 root;
    /// Which way it leans, as long as the angle, and a way for the leaf on top.
    float2 way;
    float leaf_turn;
    float bend;
    float length;
    /// How much wider than it is, to make up for those that are left out.
    float wider;
    float3 color;
    /// How high the grass is around it.
    float around;
    /// Its own number from 0 to 1.
    float own;
};

float2 turned(float angle) {
    return float2(cos(angle), sin(angle));
}

/// Blade number `index` of a square. It has no length when none grows there.
Sprout sproutAt(int2 at, uint index) {
    Sprout blade;
    uint part = index % family;
    uint first = index - part;
    float3 shared = uneven(uint3(at * 2 + 1, first));

    float2 place = bladePlace(at, first);
    Patch patch = patchAt(place, shared.yz);
    float3 growth = growthOf(patch);
    float thick = growth.x;
    float high = growth.y * 1.3;
    float pressed = growth.z;
    blade.herb = herbIn(patch, shared.x);
    Herb herb = plants.herbs[blade.herb];
    bool is_family = herb.form >= leafy;
    if (!is_family) place = bladePlace(at, index);
    float3 own = uneven(uint3(at * 2, is_family ? first : index));

    Tuft tuft = tuftAt(place, own.xz);
    if (!is_family) place = lerp(place, tuft.middle, 0.7 * own.y);
    Ground ground = groundAt(place);
    blade.root = float3(place.x, ground.height - 0.02, place.y);
    float far = length(blade.root - frame.eye);
    float ridge = ridgeAt(blade.root);
    float count = bladesAt(far, ridge);

    // The last ones are only just growing.
    float grown = saturate((count - index) / (0.12 * count + 1)) * smoothstep(0, 0.12, thick - own.z * 0.8);
    float in_tuft = 0.6 + 0.6 * tuft.own.x;
    blade.length = herb.length * high * in_tuft * (0.55 + 0.55 * own.x) * grown * heightAt(far, ridge);
    // Fewer blades hide each other less, so they need not make up for all that are left out.
    blade.wider = pow(plants.dense * square * square / count, 0.72) * (0.35 + 0.65 * grown);
    // Bent blades reach only so far up, and a few of them give no shade.
    blade.around = plants.herbs[plants.swards[patch.growth & 255].first].length * high * lerp(0.6, 0.35, pressed) * saturate(thick * 2);

    float away = atan2(place.y - tuft.middle.y, place.x - tuft.middle.x);
    float2 falls = turned(place.x * 0.21 + sin(place.y * 0.17) * 2);
    float lean = herb.lean * (0.3 + 1.4 * own.z);
    blade.way = turned(lerp(away, own.x * 6.283, 0.4)) * lean + falls * pressed * (0.5 + own.y);
    blade.leaf_turn = own.z * 6.283 + part * 1.5708;
    blade.bend = herb.bend * (0.45 + 0.9 * own.x);
    blade.own = frac(own.x + own.y);

    blade.color = herb.color * tintOf(patch);
    blade.color *= lerp(float3(0.80, 0.92, 1.05), float3(1.22, 1.08, 0.8), tuft.own.y) * (0.7 + 0.6 * own.y);
    return blade;
}

/// The light from around, above the grass.
float3 lightAround(float2 place) {
    float2 in_squares = place / square - plants.corner;
    int2 first = clamp(int2(floor(in_squares)), 0, near_squares - 1);
    float2 part = saturate(in_squares - first);
    int row = near_squares + 1;
    int at = first.y * row + first.x;
    float3 front = lerp(plants.lights[at].color, plants.lights[at + 1].color, part.x);
    float3 back = lerp(plants.lights[at + row].color, plants.lights[at + row + 1].color, part.x);
    return lerp(front, back, part.y);
}

uint packedPair(float2 pair) {
    uint2 halves = f32tof16(pair);
    return halves.x | halves.y << 16;
}

float2 unpackedPair(uint packed) {
    return f16tof32(uint2(packed & 65535, packed >> 16));
}

/// The wind bends it, and light falls on it.
Blade bladeOf(Sprout sprout) {
    float gust = gustAt(sprout.root.xz);
    float2 way = sprout.way + wind_way * gust * 0.6;
    float lean = clamp(length(way) + trembling(sprout.own, 5) * (0.04 + 0.12 * gust), 0.02, 1.3);
    float3 light = lightAround(sprout.root.xz);
    float sun = sunlit(sprout.root + float3(0, sprout.around, 0), float3(0, 1, 0), 0);

    Blade blade;
    blade.root = sprout.root;
    blade.length_and_turn = packedPair(float2(sprout.length, atan2(way.y, way.x)));
    blade.lean_and_bend = packedPair(float2(lean, sprout.bend * (1 + 0.5 * gust)));
    blade.wider_and_around = packedPair(float2(sprout.wider, sprout.around));
    blade.leaf_turn_and_herb = f32tof16(sprout.leaf_turn) | sprout.herb << 16;
    blade.color_and_sun = uint2(packedPair(sprout.color.rg), packedPair(float2(sprout.color.b, sun)));
    blade.light = uint2(packedPair(light.rg), packedPair(float2(light.b, 0)));
    return blade;
}

struct BladePoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    float3 color : COLOR;
    float3 through : THROUGH;
    float3 around : AROUND;
    float sun : SUN;
    nointerpolation float rough : ROUGH;
};

/// How much of the sun comes down between the blades. Neighbours lie in the same spots of light.
float sunBetween(float3 position, float deep, float around) {
    float3 sun = frame.sun_direction;
    float2 enters = position.xz + sun.xz / max(sun.y, 0.15) * deep * around;
    float gaps = softNoise(enters * 9, 0.03) * 0.6 + softNoise(enters * 31, 0.1) * 0.4;
    float slanted = min(1 / max(sun.y, 0.25), 1.6);
    return smoothstep(0, 0.45, gaps - 0.5 * deep * slanted) * lerp(1, 0.6, deep);
}

/// Where a strip of this length is after a part of its way, when it is bent like a piece of a circle: how far forward and how far up.
float2 alongArc(float length, float lean, float bend, float part) {
    float angle = lean + bend * part;
    return float2(cos(lean) - cos(angle), sin(angle) - sin(lean)) / max(bend, 0.01) * length;
}

/// Stands for a piece of a sheet with scanned stalks. The strip ends in a point, which is put onto the edge before it.
OnStrip onStalk(OnStrip on) {
    static const float upper = float(pieces_near - 1) / pieces_near;
    return { min(on.along / upper, 1), on.side };
}

/// The shape of a blade in still air.
struct Shape {
    /// How far forward and up from the root, how far from upright it goes on there, and how wide it is.
    float2 reached;
    float angle;
    float width;
    /// From the stem, 0, to what is on top of it, 1.
    float is_head;
};

Shape shapeOf(Herb herb, float length, float lean, float bend, float along) {
    Shape shape;
    shape.is_head = 0;
    if (herb.form <= broad) {
        shape.reached = alongArc(length, lean, bend, along);
        shape.angle = lean + bend * along;
        shape.width = herb.width * (herb.form == bare ? 1 - along * along : sqrt(along + 0.02) * (1 - along) * 2.6);
    } else if (herb.form == seeded) {
        shape.reached = alongArc(length, lean, bend, along);
        shape.angle = lean + bend * along;
        shape.is_head = along > 0.7 ? 1 : 0;
        shape.width = along > 0.7 ? herb.head * min(1, (1 - along) * 4) : herb.width;
    } else {
        // A stem up to the middle of the strip. From there on it is a leaf, or one of a few petals, and lies nearly flat.
        float on_stem = min(along * 2, 1);
        shape.reached = alongArc(length, lean, bend, on_stem);
        bool is_stem = along < 0.5;
        shape.is_head = is_stem ? 0 : 1;
        shape.angle = is_stem ? lean + bend * on_stem : 1.3;
        shape.width = is_stem ? herb.width : herb.head * (herb.form == leafy ? 0.8 : 0.45);
        float grown = min(1, length * 20);
        shape.width *= grown;
    }
    return shape;
}

/// A scanned stalk always faces the eye.
BladePoint pointOf(Blade blade, OnStrip on, bool is_stalk) {
    Herb herb = plants.herbs[blade.leaf_turn_and_herb >> 16];
    float2 length_and_turn = unpackedPair(blade.length_and_turn);
    float2 lean_and_bend = unpackedPair(blade.lean_and_bend);
    float2 wider_and_around = unpackedPair(blade.wider_and_around);
    float2 rest = unpackedPair(blade.color_and_sun.y);
    float3 plain = float3(unpackedPair(blade.color_and_sun.x), rest.x);
    float length = length_and_turn.x;
    float2 way = turned(length_and_turn.y);
    float2 leaf_way = turned(f16tof32(blade.leaf_turn_and_herb & 65535));

    Shape shape = shapeOf(herb, length, lean_and_bend.x, lean_and_bend.y, on.along);
    if (is_stalk) shape.width = length / herb.stalks / wider_and_around.x;
    bool is_leaf = herb.form >= leafy && shape.is_head > 0;
    float3 position = blade.root + float3(way.x, 0, way.y) * shape.reached.x + float3(0, shape.reached.y, 0);
    if (herb.form == umbel) position += float3(leaf_way.x, 0.4, leaf_way.y) * herb.head * 2.5 * on.along * on.along;
    if (is_leaf) {
        way = leaf_way;
        float outward = (on.along * 2 - 1) * herb.head * (herb.form == leafy ? 1.4 : 0.6) * min(1, length * 20);
        position += float3(way.x, 0.3, way.y) * outward;
    }

    float3 aside = float3(-way.y, 0, way.x);
    float3 tangent = float3(way.x, 0, way.y) * sin(shape.angle) + float3(0, 1, 0) * cos(shape.angle);
    if (!is_leaf) {
        // Seen on its edge it would be nothing, so it turns a little toward the eye.
        float3 across = normalize(cross(tangent, normalize(frame.eye - position)));
        if (dot(across, aside) < 0) across = -across;
        aside = normalize(lerp(aside, across, is_stalk ? 1 : 0.35));
    }
    float3 normal = normalize(cross(aside, tangent));
    position += aside * on.side * shape.width * wider_and_around.x * 0.5;

    float around = wider_and_around.y;
    float high = saturate((position.y - blade.root.y) / max(around, 0.01));
    float3 color = lerp(plain, herb.head_color, herb.form == leafy || is_stalk ? 0 : shape.is_head);

    BladePoint output;
    output.world = position;
    output.place = mul(frame.view, float4(position, 1));
    // Folded along the middle.
    output.normal = normalize(normal + aside * on.side * 0.45);
    output.color = color * lerp(0.55, 1.1, high);
    output.through = throughLeaf(output.color);
    output.rough = herb.rough;
    output.around = float3(unpackedPair(blade.light.x), unpackedPair(blade.light.y).x) * lerp(0.15, 1, high * sqrt(high));
    output.sun = sunBetween(position, 1 - high, around) * rest.y;
    return output;
}

struct StalkPoint {
    BladePoint blade;
    float2 uv : ON_SHEET;
    nointerpolation uint herb : HERB;
};

StalkPoint stalkPoint(Blade blade, OnStrip corner) {
    OnStrip on = onStalk(corner);
    StalkPoint output;
    output.herb = blade.leaf_turn_and_herb >> 16;
    Herb herb = plants.herbs[output.herb];
    uint which = (blade.leaf_turn_and_herb & 65535) % herb.stalks;
    output.blade = pointOf(blade, on, true);
    output.uv = float2((which + 0.5 + on.side * 0.5) / herb.stalks, 1 - on.along);
    return output;
}

float4 stalkColor(StalkPoint input, out uint samples) {
    Material sheet = plants.herbs[input.herb].sheet;
    Leaf scanned = leafAt(sheet, input.uv);
    samples = samplesOf(scanned.cover, input.uv);
    if (samples == 0) discard;

    // The game says which colour it has, and the picture what is lighter and darker on it.
    float3 differs = clamp(scanned.color / scanOf(sheet).average, 0.3, 2.5);
    input.blade.color *= differs;
    // Seeds are thick, so little light comes through them.
    input.blade.through = throughLeaf(input.blade.color) * 0.25;
    return bladeColor(input.blade);
}

float4 bladeColor(BladePoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    // At the edge of a blade these are read a little outside of it.
    float sun = saturate(input.sun);
    float3 around = max(input.around, 0);
    Tissue leaf = { max(input.color, 0), max(input.through, 0), input.rough };
    return float4(hazy(lightOn(leaf, normalize(input.normal), to_eye, sun, around), -to_eye, far), 1);
}
