// Grass, clover, flowers and whatever else is small and grows in great numbers. All of it is made of thin strips.
//
// A square holds the same blades from near and from far, scattered by a sequence in which any first part covers the whole square evenly (Martin
// Roberts, "The Unreasonable Effectiveness of Quasirandom Sequences", 2018). Farther away only a first part of them is drawn, and each is
// wider for it. So nothing jumps while the eye moves.
import plants.leaf;
import light;
import meadow;
import noise;
import plants.wind;
__exported import plants.squares;

/// How many of the blades of a whole square are drawn at this distance.
float bladesAt(float far) {
    // Up to there a blade is wider than a pixel.
    static const float thinning = 2.4;
    return plants.dense * square * square * min(1, thinning / max(far, 0.01)) / (1 + far / 70);
}

/// 1 where blades are as high as they grow, and 0 where the last ones end.
float heightAt(float far) {
    return smoothstep(1, 0.6, far / frame.blades_end);
}

/// Four blades in a row belong together where leaves and flowers grow: these are how many stand on one stem.
static const uint family = 4;

/// The place of a blade, from its number in the square.
float2 bladePlace(int2 at, uint index) {
    float2 first = uneven(uint3(at, 5)).xy;
    return (at + frac(first + (index + 1) * float2(0.7548776662, 0.5698402910))) * square;
}

/// Grass stands in tufts. The nearest one to a place: where its middle is, and three numbers of its own.
struct Tuft {
    float2 middle;
    float3 own;
};

Tuft tuftAt(float2 place) {
    static const float wide = 0.38;
    int2 cell = int2(floor(place / wide));
    Tuft nearest;
    float shortest = 1e9;
    for (int i = 0; i < 9; i++) {
        int2 here = cell + int2(i % 3, i / 3) - 1;
        float3 own = uneven(uint3(here, 77));
        float2 middle = (here + own.xy) * wide;
        float2 way = middle - place;
        float squared = dot(way, way);
        if (squared < shortest) {
            shortest = squared;
            nearest.middle = middle;
            nearest.own = frac(own * 31.7 + 0.2);
        }
    }
    return nearest;
}

/// Which herb of the sward stands there. Some do well only in patches.
Herb chooseHerb(Sward sward, float2 place, float chance) {
    Herb chosen = plants.herbs[sward.first];
    float before = 0;
    for (uint i = 0; i < sward.count; i++) {
        Herb herb = plants.herbs[sward.first + i];
        float place_in_share = (chance - before) / max(herb.until - before, 1e-6);
        before = herb.until;
        if (place_in_share < 0 || place_in_share >= 1) continue;

        float patch = smoothstep(0.42, 0.60, softNoise(place / 6 + i * 13.7, 0.03));
        // Outside of its patches the first herb of the sward takes its place.
        if (place_in_share < lerp(1, patch, herb.patchy)) chosen = herb;
        break;
    }
    return chosen;
}

struct Blade {
    Herb herb;
    float3 root;
    /// Which way it leans, and a way for the leaf on top.
    float2 way;
    float2 leaf_way;
    float length;
    /// How much wider than it is, to make up for those that are left out.
    float wider;
    float3 color;
    /// How high the grass is around it.
    float around;
    float3 own;
    /// Which one it is of its family.
    uint part;
};

float2 turned(float angle) {
    return float2(cos(angle), sin(angle));
}

/// Blade number `index` of a square. It has no length when none grows there.
Blade bladeAt(int2 at, uint index) {
    Blade blade;
    blade.part = index % family;
    uint first = index - blade.part;
    float3 shared = uneven(uint3(at * 2 + 1, first));

    float2 place = bladePlace(at, first);
    Growing growing = growingAt(place, shared.y);
    blade.herb = chooseHerb(plants.swards[growing.sward], place, shared.x);
    bool is_family = blade.herb.form >= leafy;
    if (!is_family) place = bladePlace(at, index);
    blade.own = uneven(uint3(at * 2, is_family ? first : index));

    Tuft tuft = tuftAt(place);
    if (!is_family) place = lerp(place, tuft.middle, 0.45 * blade.own.y);
    Ground ground = groundAt(place);
    blade.root = float3(place.x, ground.height - 0.02, place.y);
    float far = length(blade.root - frame.eye);
    float count = bladesAt(far);

    // Some grow higher where the soil is good. Where grass is thin, it is also short.
    float lush = softNoise(place / 13 + 31, 0.02);
    float high = (0.6 + 0.4 * lush) * (0.65 + 0.5 * tuft.own.x) * lerp(0.4, 1, growing.thick);
    // Bent blades reach only so far up.
    blade.around = high * plants.herbs[plants.swards[growing.sward].first].length * 0.6;

    // The last ones are only just growing.
    float grown = saturate((count - index) / (0.12 * count + 1)) * smoothstep(0, 0.12, growing.thick - blade.own.z * 0.8);
    blade.length = blade.herb.length * high * (0.65 + 0.5 * blade.own.x) * grown * heightAt(far);
    blade.wider = plants.dense * square * square / count * (0.35 + 0.65 * grown);

    float away = atan2(place.y - tuft.middle.y, place.x - tuft.middle.x);
    blade.way = turned(lerp(away, blade.own.x * 6.283, 0.55));
    blade.leaf_way = turned(blade.own.z * 6.283 + blade.part * 1.5708);

    blade.color = meadowColor(blade.herb.color, place, 0.02);
    blade.color *= lerp(float3(0.80, 0.92, 1.05), float3(1.22, 1.08, 0.8), tuft.own.y) * (0.75 + 0.5 * blade.own.y);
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
};

/// One point of a strip: how far it is along the blade, from 0 to 1, and on which side.
struct OnStrip {
    float along;
    float side;
};

OnStrip onStrip(uint corner, uint pieces) {
    if (corner == pieces * 2) return { 1, 0 };
    return { float(corner / 2) / pieces, corner % 2 == 0 ? -1.0 : 1.0 };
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

/// How much of the sun comes down between the blades. Neighbours lie in the same spots of light.
float sunBetween(float3 position, float deep, float around) {
    float3 sun = frame.sun_direction;
    float2 enters = position.xz + sun.xz / max(sun.y, 0.15) * deep * around;
    float gaps = softNoise(enters * 9, 0.03) * 0.6 + softNoise(enters * 31, 0.1) * 0.4;
    float slanted = min(1 / max(sun.y, 0.25), 1.6);
    return smoothstep(0, 0.35, gaps - 0.62 * deep * slanted) * lerp(1, 0.6, deep);
}

/// Where a strip of this length is after a part of its way, when it is bent like a piece of a circle: how far forward and how far up.
float2 alongArc(float length, float lean, float bend, float part) {
    float angle = lean + bend * part;
    return float2(cos(lean) - cos(angle), sin(angle) - sin(lean)) / max(bend, 0.01) * length;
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

Shape shapeOf(Blade blade, float lean, float bend, float along) {
    Herb herb = blade.herb;
    Shape shape;
    shape.is_head = 0;
    if (herb.form == bare) {
        shape.reached = alongArc(blade.length, lean, bend, along);
        shape.angle = lean + bend * along;
        shape.width = herb.width * (1 - along * along);
    } else if (herb.form == seeded) {
        shape.reached = alongArc(blade.length, lean, bend, along);
        shape.angle = lean + bend * along;
        shape.is_head = along > 0.7 ? 1 : 0;
        shape.width = along > 0.7 ? herb.head * min(1, (1 - along) * 4) : herb.width;
    } else {
        // A stem up to the middle of the strip. From there on it is a leaf, or one of a few petals, and lies nearly flat.
        float on_stem = min(along * 2, 1);
        shape.reached = alongArc(blade.length, lean, bend, on_stem);
        bool is_stem = along < 0.5;
        shape.is_head = is_stem ? 0 : 1;
        shape.angle = is_stem ? lean + bend * on_stem : 1.3;
        shape.width = is_stem ? herb.width : herb.head * 0.8;
        float grown = min(1, blade.length * 20);
        shape.width *= grown;
    }
    return shape;
}

BladePoint pointOf(Blade blade, OnStrip on) {
    Herb herb = blade.herb;
    // Gusts press it down along the wind.
    float gust = gustAt(blade.root.xz);
    float2 way = blade.way * (herb.lean * (0.3 + 1.4 * blade.own.z) + 0.2) + wind_way * gust * 0.75;
    float lean = length(way) - 0.2 + trembling(blade.own.x + blade.own.y, 5) * (0.04 + 0.12 * gust);
    float bend = herb.bend * (0.45 + 0.9 * blade.own.x) * (1 + 0.5 * gust);
    way = normalize(way);

    Shape shape = shapeOf(blade, clamp(lean, 0.02, 1.3), bend, on.along);
    bool is_leaf = herb.form >= leafy && shape.is_head > 0;
    float3 position = blade.root + float3(way.x, 0, way.y) * shape.reached.x + float3(0, shape.reached.y, 0);
    if (is_leaf) {
        way = blade.leaf_way;
        float outward = (on.along * 2 - 1) * herb.head * 1.4 * min(1, blade.length * 20);
        position += float3(way.x, 0.3, way.y) * outward;
    }

    float3 aside = float3(-way.y, 0, way.x);
    float3 tangent = float3(way.x, 0, way.y) * sin(shape.angle) + float3(0, 1, 0) * cos(shape.angle);
    if (!is_leaf) {
        // Seen on its edge it would be nothing, so it turns a little toward the eye.
        float3 across = normalize(cross(tangent, normalize(frame.eye - position)));
        if (dot(across, aside) < 0) across = -across;
        aside = normalize(lerp(aside, across, 0.35));
    }
    float3 normal = normalize(cross(aside, tangent));
    position += aside * on.side * shape.width * blade.wider * 0.5;

    float high = saturate((position.y - blade.root.y) / max(blade.around, 0.01));
    float3 color = lerp(blade.color, herb.head_color, herb.form == leafy ? 0 : shape.is_head);

    BladePoint output;
    output.world = position;
    output.place = mul(frame.view, float4(position, 1));
    // Folded along the middle.
    output.normal = normalize(normal + aside * on.side * 0.45);
    output.color = color * lerp(0.55, 1.1, high);
    output.through = throughLeaf(output.color);
    output.around = lightAround(blade.root.xz) * lerp(0.10, 1, high * high);
    output.sun = sunBetween(position, 1 - high, blade.around) * sunlit(position, float3(0, 1, 0), 0);
    return output;
}

float4 bladeColor(BladePoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    Leaf leaf = { input.color, input.through, 0.42 };
    return float4(hazy(lightOn(leaf, normalize(input.normal), to_eye, input.sun, input.around), -to_eye, far), 1);
}
