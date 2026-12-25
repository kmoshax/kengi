// Trees, bushes, palms, ferns: whatever has a stem, branches and leaves.
//
// The leaves of a tree lie in no order. From afar only a first part of them is drawn, and each is larger for it, so a tree gets lighter with
// every step away and never changes at once (after Robert Cook and others, "Stochastic Simplification of Aggregate Detail", 2007).
import light;
import lit;
import noise;
import plants.leaf;
import plants.wind;
__exported import plants.squares;
__exported import plants.strips;

/// The tree of a square, if one grows there. Its place and how it is turned are always the same. trunks.zig does the same.
struct Place {
    float2 at;
    float2 turn;
    float size;
    uint kind;
    uint model;
    /// Decides who stays when some are left out.
    float rank;
};

Place placeIn(int2 square_at, uint4 grows) {
    float3 own = uneven(uint3(square_at, 21));
    float3 other = uneven(uint3(square_at, 22));

    Place place;
    place.at = (square_at + margin + (1 - 2 * margin) * own.xy) * square;
    place.turn = float2(cos(own.z * 6.283), sin(own.z * 6.283));
    place.kind = grows.x - 1;
    place.size = grows.y / float(size_parts);
    place.model = uint(other.x * plants.kinds[place.kind].model_count);
    place.rank = other.y;
    return place;
}

/// From two numbers of 16 bits back to a direction.
float3 unpackedWay(uint packed) {
    float2 flat = float2(packed & 65535, packed >> 16) / 65535 * 2 - 1;
    float3 way = float3(flat.x, 1 - abs(flat.x) - abs(flat.y), flat.y);
    if (way.y < 0) way.xz = (1 - abs(way.zx)) * select(way.xz < 0, -1.0, 1.0);
    return normalize(way);
}

/// From the space of the model into the world. Whoever stands crowded is narrower.
float3 placeOn(Tree tree, float3 at) {
    at.xz *= tree.narrow;
    return tree.at + turnedWith(tree, at) * tree.size;
}

float3 turnedWith(Tree tree, float3 way) {
    return float3(way.x * tree.turn.x - way.z * tree.turn.y, way.y, way.x * tree.turn.y + way.z * tree.turn.x);
}

/// Where the wind carries a place on a tree. The higher and the farther from the stem, the more it moves.
float3 swayed(Tree tree, Kind kind, float3 at) {
    float gust = gustAt(tree.at.xz);
    float high = at.y / kind.height;
    float outward = length(at.xz) / kind.reach;
    float own = dot(tree.at.xz, float2(0.37, 0.71));

    float lean = kind.sways * kind.height * high * high * (0.05 * gust + 0.006 * trembling(own, 1.1));
    float3 moved = float3(wind_way.x, 0, wind_way.y) * lean;
    // Each branch swings in its own time.
    float branch = own + floor(at.y / kind.height * 5) * 0.37 + atan2(at.z, at.x) * 0.5;
    moved.y += kind.sways * kind.reach * outward * outward * 0.05 * trembling(branch, 1.7) * (0.3 + gust);
    return at + moved;
}

struct LeafPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    /// Across the leaf, from -1 to 1, and along it, from 0 to 1.
    float2 on_leaf : ON_LEAF;
    float3 around : AROUND;
    float sun : SUN;
    nointerpolation float3 color : COLOR;
    nointerpolation float rough : ROUGH;
    nointerpolation uint kind : KIND;
};

/// How wide a leaf is on its way from the stalk to the tip, compared with its widest place.
float leafWidth(uint form, float along) {
    if (form == needle) return along < 0.9 ? 1 : 0.6;
    if (form == long) return saturate(along * 8 + 0.15) * (1 - along * along * along);
    float peak = form == pointed ? 0.38 : 0.52;
    float share = along < peak ? along / peak : (1 - along) / (1 - peak);
    return pow(saturate(share), form == pointed ? 0.8 : 0.6);
}

struct OnTree {
    float3 at;
    float3 normal;
    float grown;
    float open;
};

/// One corner of leaf number `index` in the space of the tree. No more than `tree.leaves` are there.
OnTree leafAt(Tree tree, Kind kind, Model model, uint index, OnStrip on) {
    Spray spray = model.sprays[index % model.spray_count];
    uint part = index / model.spray_count;
    float3 own = uneven(uint3(index, tree.model, 9));
    float3 way = unpackedWay(spray.way);
    float3 side = normalize(cross(way, abs(way.y) > 0.95 ? float3(1, 0, 0) : float3(0, 1, 0)));
    float3 above = cross(side, way);

    // The last leaves are only just growing.
    float grown = saturate((tree.leaves - index) / (0.2 * tree.leaves + 0.01));
    float length = kind.leaf_length * tree.larger * (0.75 + 0.5 * own.x) * grown;
    float width = kind.leaf_width * tree.larger * (0.8 + 0.4 * own.y) * grown;

    // Large ones begin farther in, so that the tree does not grow with them.
    float3 at = spray.at - way * (length - length / tree.larger) * 0.5;
    // One sits at the end of the shoot, and the others left and right of it.
    if (kind.together > 1) {
        uint pair = (part + 1) / 2;
        at += way * kind.leaf_length * 0.45 * (kind.together / 2 - pair);
        if (part > 0) way = normalize(way * 0.6 + side * (part % 2 == 0 ? -0.8 : 0.8) + (own - 0.5) * 0.5);
    }

    float3 aside = normalize(cross(way, above) + (own.zxy - 0.5) * 1.8);
    float3 normal = normalize(cross(aside, way));
    if (normal.y < 0) { normal = -normal; }
    float along = on.along;
    float across = on.side * leafWidth(kind.leaf_form, along);

    OnTree point;
    point.at = at + way * length * along - float3(0, 1, 0) * kind.limp * length * along * along;
    // Folded along its middle, like a book that is not quite open.
    point.at += (aside * across + normal * abs(across) * 0.25) * width * 0.5;
    point.normal = normalize(normal + aside * across * -0.35 + way * kind.limp * along * 0.8);
    point.grown = grown;
    point.open = spray.open;
    return point;
}

LeafPoint leafPoint(Tree tree, uint index, OnStrip on) {
    Kind kind = plants.kinds[tree.kind];
    Model model = kind.models[tree.model];
    OnTree point = leafAt(tree, kind, model, index, on);
    float3 own = uneven(uint3(index, tree.model, 10));

    // Leaves flutter when a gust comes.
    float gust = gustAt(tree.at.xz);
    float flutter = trembling(own.x * 9, 6) * (0.10 + 0.5 * gust) * kind.sways;
    float3 at = swayed(tree, kind, point.at) + point.normal * flutter * on.along * kind.leaf_length * tree.larger * 0.5;

    // From the middle of the crown outward. Large leaves stand for many small ones, which together are lit like a part of a ball.
    float3 middle = float3(0, lerp(model.leaves_from, model.height, 0.45), 0);
    float3 outward = normalize((point.at - middle) / float3(model.reach, (model.height - model.leaves_from) * 0.55, model.reach) + float3(0, 0.15, 0));
    float together = saturate((tree.larger - 1) * 0.35) * 0.75;

    LeafPoint output;
    output.world = placeOn(tree, at);
    output.place = mul(frame.view, float4(output.world, 1));
    float3 normal = turnedWith(tree, point.normal);
    outward = turnedWith(tree, outward);
    output.normal = normalize(lerp(normal, outward, together));
    output.on_leaf = float2(on.side, on.along);
    output.kind = tree.kind;

    // Where trees stand close together, light comes only from above, and at the edge of a forest also from its open side.
    float high = saturate((point.at.y - model.leaves_from) / (model.height - model.leaves_from));
    float aside = saturate(0.5 + 0.5 * dot(outward.xz, tree.room));
    float shut = tree.crowded * (1 - high * high) * (1 - 0.7 * aside * saturate(length(tree.room) * 1.5));
    float open = point.open * (1 - 0.93 * shut);
    output.around = lightOfProbe(*frame.open, output.normal) * open;
    output.sun = sunlit(output.world, frame.sun_direction, 0);

    // Every tree is a little different, and so is every leaf.
    float of_tree = frac(dot(tree.at.xz, float2(0.137, 0.713)));
    float3 color = kind.leaf_color * lerp(float3(0.82, 0.88, 0.85), float3(1.22, 1.12, 0.95), of_tree);
    // Many leaves together shine toward every side.
    output.rough = lerp(kind.leaf_rough, 1, saturate((tree.larger - 1) * 0.7));
    output.color = color * lerp(0.7 + 0.6 * own.y, 1, saturate(tree.larger * 0.2 - 0.2));
    return output;
}

float4 leafColor(LeafPoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    // Veins, for whoever looks closely.
    float across = abs(input.on_leaf.x);
    float middle = smoothstep(0.10, 0.02, across);
    float veins = smoothstep(0.35, 0.1, abs(frac(input.on_leaf.y * 7 - across * 1.6) - 0.5)) * 0.5;
    float near = saturate(1.5 - far * 0.25);
    float3 color = input.color * (1 + (middle * 0.6 + veins * 0.25) * near);

    Leaf leaf = { color, throughLeaf(color) * (1 - middle * near * 0.6), input.rough };
    return float4(hazy(lightOn(leaf, normalize(input.normal), to_eye, input.sun, input.around), -to_eye, far), 1);
}

struct StickPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 normal : NORMAL;
    /// Around the stem and along it, in metres.
    float2 on_bark : ON_BARK;
    float3 around : AROUND;
    float sun : SUN;
    nointerpolation uint kind : KIND;
    nointerpolation float radius : RADIUS;
};

/// `corner` counts around the lower end of a stick, and then around the upper one.
StickPoint stickPoint(Tree tree, uint index, uint corner, uint sides) {
    Kind kind = plants.kinds[tree.kind];
    Model model = kind.models[tree.model];
    Stick stick = model.sticks[index];
    bool is_upper = corner > sides;
    float turn = float(corner % (sides + 1)) / sides * 6.28319;
    float3 at = is_upper ? stick.to : stick.from;
    float3 way = unpackedWay(is_upper ? stick.to_way : stick.from_way);
    float radius = is_upper ? stick.to_radius : stick.from_radius;

    // At the ground the stem is wider, where its roots begin.
    float low = saturate(1 - at.y / (kind.height * 0.05 + 0.01));
    float roots = 1 + low * low * (0.45 + 0.35 * sin(turn * 5 + 2));

    // The same beginning around every end, so that sticks fit together.
    float3 side = normalize(cross(way, abs(way.z) > 0.9 ? float3(1, 0, 0) : float3(0, 0, 1)));
    float3 above = cross(side, way);
    float3 normal = side * cos(turn) + above * sin(turn);

    // A thin one is never thinner than a part of a pixel, or it would flicker.
    float pixel = tree.far * frame.tan_y * 2 / frame.drawn.y;
    float shown = max(radius * roots, pixel * 0.4 / tree.size);

    StickPoint output;
    float3 place = swayed(tree, kind, at) + normal * shown;
    output.world = placeOn(tree, place);
    output.place = mul(frame.view, float4(output.world, 1));
    output.normal = turnedWith(tree, normal);
    output.on_bark = float2(turn / 6.28319, at.y);
    output.kind = tree.kind;
    output.radius = radius;

    float high = saturate((at.y - model.leaves_from) / (model.height - model.leaves_from));
    float under = smoothstep(model.leaves_from * 1.1, model.leaves_from * 0.5, at.y);
    float open = lerp(0.25 + 0.3 * high, 0.6, under) * (1 - 0.88 * tree.crowded * (1 - 0.5 * saturate(dot(output.normal.xz, tree.room))));
    output.around = lightOfProbe(*frame.open, output.normal) * open;
    output.sun = sunlit(output.world, output.normal, 0);
    return output;
}

float4 barkColor(StickPoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    Kind kind = plants.kinds[input.kind];

    // Furrows run along the stem, and split it into long plates.
    float around = input.radius * 6.283;
    float pixel_size = far * frame.tan_y * 2 / frame.drawn.y;
    float2 on = float2(input.on_bark.x * max(1, round(around / 0.09)) * 0.64, input.on_bark.y * 1.7);
    float plates = softNoise(on * float2(2, 0.55) + softNoise(on * 0.8, pixel_size) * 0.7, pixel_size * 8);
    float fine = softNoise(on * float2(9, 4), pixel_size * 40);
    float furrows = smoothstep(0.28, 0.62, plates);
    float height = (furrows * 0.8 + fine * 0.2) * kind.furrow;
    float3 normal = bumped(input.world, normalize(input.normal), height * saturate(input.radius * 8));

    float3 color = kind.bark_color * lerp(0.35, 1.15, furrows) * (0.7 + 0.6 * fine);
    // Moss likes the shade, near the ground.
    float moss = smoothstep(0.45, 0.75, softNoise(input.world.xz * 1.3 + input.world.y * 0.4, pixel_size) + 0.25 * saturate(1 - input.on_bark.y * 0.5) - 0.12);
    color = lerp(color, float3(0.035, 0.055, 0.014) * (0.6 + fine), moss * 0.6 * saturate(input.radius * 10));

    float facing = saturate(dot(normal, frame.sun_direction));
    float3 light = frame.sun_light * facing * input.sun + input.around * lerp(0.4, 1, furrows);
    return float4(hazy(color * light, -to_eye, far), 1);
}
