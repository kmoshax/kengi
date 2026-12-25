// Grass, clover, flowers and whatever else is small and grows in great numbers. All of it is made of thin strips.
//
// A square holds the same blades from near and from far, scattered by a sequence in which any first part covers the whole square evenly (Martin
// Roberts, "The Unreasonable Effectiveness of Quasirandom Sequences", 2018). Farther away only a first part of them is drawn, and each is
// wider for it. So nothing jumps while the eye moves.
import meadow;
import moving;
import noise;
import plants.wind;
__exported import plants.patches;
__exported import plants.small;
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

uint packedPair(float2 pair) {
    uint2 halves = f32tof16(pair);
    return halves.x | halves.y << 16;
}

float2 unpackedPair(uint packed) {
    return f16tof32(uint2(packed & 65535, packed >> 16));
}

Stands standsAt(Sprout sprout, float time) {
    float gust = gustAt(sprout.root.xz, time);
    float2 way = sprout.way + wind_way * gust * 0.6;
    float lean = clamp(length(way) + trembling(sprout.own, 5, time) * (0.04 + 0.12 * gust), 0.02, 1.3);
    return { packedPair(float2(atan2(way.y, way.x), lean)), packedPair(float2(sprout.bend * (1 + 0.5 * gust), 0)) };
}

Blade bladeOf(Sprout sprout) {
    Blade blade;
    blade.root = sprout.root;
    blade.stands = standsAt(sprout, frame.time);
    blade.stood = standsAt(sprout, frame.before.time);
    blade.length_and_blue = packedPair(float2(sprout.length, sprout.color.b));
    blade.red_and_green = packedPair(sprout.color.rg);
    blade.wider_and_around = packedPair(float2(sprout.wider, sprout.around));
    blade.leaf_turn_and_herb = f32tof16(sprout.leaf_turn) | sprout.herb << 16;
    return blade;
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

/// One place on a blade.
struct OnBlade {
    float3 position;
    float3 normal;
    float is_head;
};

/// A scanned stalk always faces the eye.
OnBlade onBlade(Blade blade, Stands stands, OnStrip on, bool is_stalk) {
    Herb herb = plants.herbs[blade.leaf_turn_and_herb >> 16];
    float2 turn_and_lean = unpackedPair(stands.turn_and_lean);
    float2 way = turned(turn_and_lean.x);
    float2 leaf_way = turned(f16tof32(blade.leaf_turn_and_herb & 65535));
    float length = unpackedPair(blade.length_and_blue).x;
    float wider = unpackedPair(blade.wider_and_around).x;

    Shape shape = shapeOf(herb, length, turn_and_lean.y, unpackedPair(stands.bend).x, on.along);
    if (is_stalk) shape.width = length / herb.stalks / wider;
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

    OnBlade output;
    output.position = position + aside * on.side * shape.width * wider * 0.5;
    // Folded along the middle.
    output.normal = normalize(normal + aside * on.side * 0.45);
    output.is_head = shape.is_head;
    return output;
}

SmallPoint pointOf(Blade blade, OnStrip on, bool is_stalk) {
    Herb herb = plants.herbs[blade.leaf_turn_and_herb >> 16];
    OnBlade here = onBlade(blade, blade.stands, on, is_stalk);
    float around = unpackedPair(blade.wider_and_around).y;
    float high = saturate((here.position.y - blade.root.y) / max(around, 0.01));
    float3 plain = float3(unpackedPair(blade.red_and_green), unpackedPair(blade.length_and_blue).y);
    float3 color = lerp(plain, herb.head_color, herb.form == leafy || is_stalk ? 0 : here.is_head);

    SmallPoint output;
    output.place = mul(frame.view, float4(here.position, 1));
    output.normal = here.normal;
    output.color = color * lerp(0.55, 1.1, high);
    output.open = lerp(open_between, 1, high * sqrt(high));
    output.sun = sunBetween(here.position, 1 - high, around);
    output.moved = movedFrom(onBlade(blade, blade.stood, on, is_stalk).position, here.position);
    output.rough = herb.rough;
    output.nature = thin;
    return output;
}

struct StalkPoint {
    SmallPoint small;
    float2 uv : ON_SHEET;
    nointerpolation uint herb : HERB;
};

StalkPoint stalkPoint(Blade blade, OnStrip corner) {
    OnStrip on = onStalk(corner);
    StalkPoint output;
    output.herb = blade.leaf_turn_and_herb >> 16;
    Herb herb = plants.herbs[output.herb];
    uint which = (blade.leaf_turn_and_herb & 65535) % herb.stalks;
    output.small = pointOf(blade, on, true);
    output.uv = float2((which + 0.5 + on.side * 0.5) / herb.stalks, 1 - on.along);
    return output;
}

Seen stalkSeen(StalkPoint input) {
    Material sheet = plants.herbs[input.herb].sheet;
    Leaf scanned = leafAt(sheet, input.uv);
    if (!isCovered(scanned.cover, input.uv, frame.turn)) discard;

    // The game says which colour it has, and the picture what is lighter and darker on it.
    Seen seen = seenSmall(input.small);
    seen.color *= clamp(scanned.color / scanOf(sheet).average, 0.3, 2.5);
    // Seeds are thick, so little light comes through them.
    seen.share = 0.25;
    return seen;
}
