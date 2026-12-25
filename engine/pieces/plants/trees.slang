// Trees, bushes, palms, ferns: whatever has a stem, branches and leaves, and between those a dark body.
//
// The leaves of a tree lie in no order. From afar only a first part of them is drawn, and each is larger for it, so a tree gets lighter with
// every step away and never changes at once (after Robert Cook and others, "Stochastic Simplification of Aggregate Detail", 2007).
import lit;
import materials;
import noise;
import moving;
import plants.wind;
__exported import plants.small;
__exported import plants.squares;
__exported import plants.strips;

/// The tree of a square, if one grows there. Its place and how it is turned are always the same. `placeIn` in places.zig says where, too.
struct Planted {
    float2 at;
    /// Where it comes out of the ground, for whoever has asked how high that is.
    float3 foot;
    float2 turn;
    float size;
    uint kind;
    /// Decides which model it is, and who stays when some are left out, from 0 to 1.
    float pick;
    float rank;
};

Planted plantedIn(int2 square_at, uint4 grows) {
    float3 own = uneven(uint3(square_at, 21));
    float3 other = uneven(uint3(square_at, 22));

    Planted planted = {};
    planted.at = (square_at + margin + (1 - 2 * margin) * own.xy) * square;
    planted.turn = float2(cos(own.z * 6.283), sin(own.z * 6.283));
    planted.kind = grows.x - 1;
    planted.size = grows.y / float(size_parts);
    planted.pick = other.x;
    planted.rank = other.y;
    return planted;
}

/// From two numbers of 16 bits back to a direction.
float3 unpackedWay(uint packed) {
    float2 flat = float2(packed & 65535, packed >> 16) / 65535 * 2 - 1;
    float3 way = float3(flat.x, 1 - abs(flat.x) - abs(flat.y), flat.y);
    if (way.y < 0) way.xz = (1 - abs(way.zx)) * select(way.xz < 0, -1.0, 1.0);
    return normalize(way);
}

/// From six numbers of 5 bits: how much light comes from one direction (Gary McTaggart's ambient cube, 2004).
float lightFrom(uint packed, float3 way) {
    float3 squared = way * way;
    uint3 shifts = select(way > 0, uint3(0, 10, 20), uint3(5, 15, 25));
    float3 roots = float3(packed >> shifts & 31) / 31;
    return dot(squared, roots * roots);
}

/// How much of the light from the whole sky. `skyAt` in crown.zig does the same.
float skyLight(uint packed) {
    float4 roots = float4(packed >> uint4(0, 5, 20, 25) & 31) / 31;
    float above = float(packed >> 10 & 31) / 31;
    return 0.45 * above * above + 0.55 * dot(roots * roots, 0.25);
}

/// From the space of the model into the world. Whoever stands crowded is narrower.
float3 placeOn(Tree tree, float3 at) {
    at.xz *= tree.wide;
    return tree.at + turnedWith(tree, at) * tree.size;
}

float3 turnedWith(Tree tree, float3 way) {
    way.x *= tree.mirrored;
    return float3(way.x * tree.turn.x - way.z * tree.turn.y, way.y, way.x * tree.turn.y + way.z * tree.turn.x);
}

float3 turnedBack(Tree tree, float3 way) {
    return float3((way.x * tree.turn.x + way.z * tree.turn.y) * tree.mirrored, way.y, way.z * tree.turn.x - way.x * tree.turn.y);
}

/// How much of the sun its own leaves let through. Shadow maps know it near the eye. Farther away they are too coarse for a crown, and
/// what was found out while the tree grew is better.
float sunInCrown(Tree tree, uint light) {
    return lerp(1, lightFrom(light, turnedBack(tree, frame.sun_direction)), smoothstep(15, 90, tree.far));
}

/// Every tree is a little different.
float3 leafColorOf(Tree tree, Kind kind) {
    float own = frac(dot(tree.at.xz, float2(0.137, 0.713)));
    return kind.leaf_color * lerp(float3(0.82, 0.88, 0.85), float3(1.22, 1.12, 0.95), own);
}

/// Dead leaves hang on the lowest branches. `own` is a number of the leaf from 0 to 1.
bool isWithered(Kind kind, Model model, float height, float own) {
    float high = (height - model.leaves_from) / max(model.height - model.leaves_from, 0.01);
    return high + (own - 0.5) * 0.1 < kind.withers;
}

/// Where the wind carries a place on a tree. The higher and the farther from the stem, the more it moves.
float3 swayed(Tree tree, Kind kind, float3 at, float time) {
    float gust = gustAt(tree.at.xz, time);
    float high = at.y / kind.height;
    float outward = length(at.xz) / kind.reach;
    float own = dot(tree.at.xz, float2(0.37, 0.71));

    float lean = kind.sways * kind.height * high * high * (0.05 * gust + 0.006 * trembling(own, 1.1, time));
    float3 moved = float3(wind_way.x, 0, wind_way.y) * lean;
    // Each branch swings in its own time.
    float branch = own + floor(at.y / kind.height * 5) * 0.37 + atan2(at.z, at.x) * 0.5;
    moved.y += kind.sways * kind.reach * outward * outward * 0.05 * trembling(branch, 1.7, time) * (0.3 + gust);
    return at + moved;
}

struct LeafPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    /// Across the leaf, from -1 to 1, and along it, from 0 to 1.
    float2 on_leaf : ON_LEAF;
    float open : OPEN;
    float sun : SUN;
    nointerpolation float3 color : COLOR;
    nointerpolation float rough : ROUGH;
    nointerpolation uint kind : KIND;
    /// Which of the leaves on its sheet it looks like.
    nointerpolation float2 on_sheet : ON_SHEET;
};

/// How wide a leaf is on its way from the stalk to the tip, compared with its widest place.
float leafWidth(uint form, float along) {
    if (form == long) return saturate(along * 8 + 0.15) * (1 - along * along * along);
    float peak = form == pointed ? 0.38 : 0.52;
    float share = along < peak ? along / peak : (1 - along) / (1 - peak);
    return pow(saturate(share), form == pointed ? 0.8 : 0.6);
}

/// How wide the picture of a leaf is, compared with its length.
float widthOnSheet(Kind kind) {
    float upright = float(kind.on_sheet.y) / kind.on_sheet.x;
    return kind.lies_on_sheet == 1 ? 1 / upright : upright;
}

struct OnTree {
    float3 at;
    float3 normal;
    uint light;
};

/// One corner of leaf number `index` in the space of the tree. No more than `tree.leaves` are there. One that is cut out of a sheet
/// needs room for the whole picture.
OnTree leafCorner(Tree tree, Kind kind, Model model, uint index, OnStrip on, bool is_cut) {
    Spray spray = model.sprays[index % model.spray_count];
    uint part = index / model.spray_count;
    float3 own = uneven(uint3(index, tree.model, 9));
    float3 way = unpackedWay(spray.way);
    float3 side = normalize(cross(way, abs(way.y) > 0.95 ? float3(1, 0, 0) : float3(0, 1, 0)));
    float3 above = cross(side, way);

    // The last leaves are only just growing.
    float grown = saturate((tree.leaves - index) / (0.2 * tree.leaves + 0.01));
    // A long one mostly gets wider, because it would reach out of the crown.
    float longer = kind.leaf_form >= long ? sqrt(tree.larger) : tree.larger;
    float length = kind.leaf_length * longer * (0.75 + 0.5 * own.x) * grown;
    float width = kind.leaf_width * tree.larger * tree.larger / longer * (0.8 + 0.4 * own.y) * grown;
    if (is_cut) width = length * widthOnSheet(kind);

    // Large ones begin farther in, so that the tree does not grow with them.
    float3 at = spray.at - way * (length - length / longer) * 0.5;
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
    float across = on.side * (is_cut ? 1 : leafWidth(kind.leaf_form, along));

    OnTree point;
    point.at = at + way * length * along - float3(0, 1, 0) * kind.limp * length * along * along;
    // Folded along its middle, like a book that is not quite open.
    point.at += (aside * across + normal * abs(across) * 0.25) * width * 0.5;
    point.normal = normalize(normal + aside * across * -0.35 + way * kind.limp * along * 0.8);
    point.light = spray.light;
    return point;
}

/// Leaves flutter when a gust comes. `own` is a number from 0 to 1 for each of them.
float3 leafInWind(Tree tree, Kind kind, OnTree point, float along, float own, float time) {
    float gust = gustAt(tree.at.xz, time);
    float flutter = trembling(own * 9, 6, time) * (0.10 + 0.5 * gust) * kind.sways;
    return placeOn(tree, swayed(tree, kind, point.at, time) + point.normal * flutter * along * kind.leaf_length * tree.larger * 0.5);
}

LeafPoint leafPoint(Tree tree, uint index, OnStrip on, bool is_near) {
    Kind kind = plants.kinds[tree.kind];
    Model model = kind.models[tree.model];
    OnTree point = leafCorner(tree, kind, model, index, on, is_near && isScan(kind.sheet.kind));
    float3 own = uneven(uint3(index, tree.model, 10));

    // Large leaves stand for many small ones, which together are lit like a part of a ball.
    float3 outward = normalize((point.at - model.middle) / float3(model.reach, (model.height - model.leaves_from) * 0.5, model.reach) + float3(0, 0.15, 0));
    float together = saturate((tree.larger - 1) * 0.35) * 0.75;

    LeafPoint output;
    output.world = leafInWind(tree, kind, point, on.along, own.x, frame.time);
    output.before = leafInWind(tree, kind, point, on.along, own.x, frame.before.time);
    output.place = mul(frame.view, float4(output.world, 1));
    float3 normal = turnedWith(tree, point.normal);
    outward = turnedWith(tree, outward);
    output.normal = normalize(lerp(normal, outward, together));
    output.on_leaf = float2(on.side, on.along);
    output.kind = tree.kind;
    output.on_sheet = floor(own.xz * 0.999 * kind.on_sheet);

    output.open = skyLight(point.light);
    output.sun = sunInCrown(tree, point.light);

    // Many leaves together shine toward every side.
    output.rough = lerp(kind.leaf_rough, 1, saturate((tree.larger - 1) * 0.7));
    output.color = (isWithered(kind, model, point.at.y, own.z) ? kind.withered : leafColorOf(tree, kind)) * lerp(0.7 + 0.6 * own.y, 1, saturate(tree.larger * 0.2 - 0.2));
    return output;
}

/// `moved` is only known where it is drawn.
SmallPoint smallLeaf(LeafPoint leaf) {
    return { leaf.place, leaf.normal, leaf.color, leaf.open, leaf.sun, movedFrom(leaf.before, leaf.world), leaf.rough, crown };
}

/// A leaf that is large on the screen. If its kind has a sheet, it is cut out of that.
Seen leafSeen(LeafPoint input) {
    Kind kind = plants.kinds[input.kind];
    Seen seen = { input.color, input.rough, normalize(input.normal), crown, 1, saturate(input.open), saturate(input.sun), movedFrom(input.before, input.world) };
    if (!isScan(kind.sheet.kind)) return withVeins(seen, input);

    float2 in_picture = float2(input.on_leaf.x * 0.5 + 0.5, 1 - input.on_leaf.y);
    if (kind.lies_on_sheet == 1) in_picture = in_picture.yx;
    float2 on_sheet = (input.on_sheet + in_picture) / kind.on_sheet;
    Leaf scanned = leafAt(kind.sheet, on_sheet);
    if (!isCovered(scanned.cover, on_sheet, frame.turn)) discard;

    // The game says how green it is, and the picture what is lighter and darker on it.
    seen.color *= clamp(scanned.color / scanOf(kind.sheet).average, 0.3, 2);
    seen.rough = scanned.rough;
    return seen;
}

Seen withVeins(Seen seen, LeafPoint input) {
    float far = length(frame.eye - input.world);

    // Veins, for whoever looks closely.
    float across = abs(input.on_leaf.x);
    float middle = smoothstep(0.10, 0.02, across);
    float veins = smoothstep(0.35, 0.1, abs(frac(input.on_leaf.y * 7 - across * 1.6) - 0.5)) * 0.5;
    float near = saturate(1.5 - far * 0.25);
    seen.color *= 1 + (middle * 0.6 + veins * 0.25) * near;
    seen.share = 1 - middle * near * 0.6;
    return seen;
}

struct StickPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    /// Around the stem, from 0 to 1, and along it, in metres.
    float2 on_bark : ON_BARK;
    float open : OPEN;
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
    output.world = placeOn(tree, swayed(tree, kind, at, frame.time) + normal * shown);
    output.before = placeOn(tree, swayed(tree, kind, at, frame.before.time) + normal * shown);
    output.place = mul(frame.view, float4(output.world, 1));
    output.normal = turnedWith(tree, normal);
    output.on_bark = float2(float(corner % (sides + 1)) / sides, dot(at, normalize(stick.to - stick.from)) * tree.size);
    output.kind = tree.kind;
    output.radius = stick.from_radius * tree.size;

    // Sticks have no light of their own, so they take that of the body at the same side.
    float high = saturate((at.y - model.leaves_from) / (model.height - model.leaves_from));
    bool is_alone = tree.model < kind.models_each;
    output.open = lerp(is_alone ? 0.55 : 0.12, 0.3, high);
    return output;
}

/// No light goes through a stick.
Seen barkSeen(StickPoint input) {
    float far = length(frame.eye - input.world);
    Material bark = plants.kinds[input.kind].bark;

    // The pictures go around the stem a whole number of times.
    float around = input.radius * 6.28319;
    float2 on_bark = float2(input.on_bark.x * around * fittingAround(bark, around), input.on_bark.y);
    Look look = materialAlong(bark, placeHere(input.world, normalize(input.normal)), on_bark);

    // Moss likes the shade, near the ground.
    float pixel_size = far * frame.tan_y * 2 / frame.drawn.y;
    float moss = smoothstep(0.45, 0.75, softNoise(input.world.xz * 1.3 + input.world.y * 0.4, pixel_size) + 0.25 * saturate(1 - input.on_bark.y * 0.5) - 0.12);
    float3 color = lerp(look.surface.color, float3(0.035, 0.055, 0.014) * (0.6 + look.height), moss * 0.6 * saturate(input.radius * 10));

    return { color, look.surface.rough, look.normal, crown, 0, input.open * look.shade, look.sun, movedFrom(input.before, input.world) };
}

struct BodyPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    /// In metres, in the space of the tree.
    float3 on_body : ON_BODY;
    float3 around : AROUND;
    float sun : SUN;
    /// 0 within the crown, and 1 where the body stands for its leaves.
    nointerpolation float rim : RIM;
    nointerpolation float3 color : COLOR;
};

float3 bodyAt(Tree tree, Model model, uint corner) {
    BodyCorner on = model.body[corner];
    if (tree.body < 1) return lerp(model.middle, on.deep, tree.body);
    float rim = tree.body - 1;
    return lerp(on.deep, on.rim, rim * rim);
}

BodyPoint bodyPoint(Tree tree, uint corner) {
    Kind kind = plants.kinds[tree.kind];
    Model model = kind.models[tree.model];
    BodyCorner on = model.body[corner];
    float3 at = bodyAt(tree, model, corner);

    BodyPoint output;
    output.on_body = at * tree.size + float3(tree.at.x, 0, tree.at.z);
    output.world = placeOn(tree, swayed(tree, kind, at, frame.time));
    output.before = placeOn(tree, swayed(tree, kind, at, frame.before.time));
    output.place = mul(frame.view, float4(output.world, 1));
    output.normal = turnedWith(tree, unpackedWay(on.normal));
    output.rim = saturate(tree.body - 1);
    output.around = lightOfProbe(*frame.open, output.normal) * lerp(skyLight(on.deep_light), skyLight(on.rim_light), output.rim);
    float own_sun = lerp(sunInCrown(tree, on.deep_light), sunInCrown(tree, on.rim_light), output.rim);
    output.sun = min(sunlit(output.world, frame.sun_direction, 0), own_sun);
    output.color = isWithered(kind, model, at.y, 0.5) ? kind.withered : leafColorOf(tree, kind);
    return output;
}

/// Leaves too small to be seen one by one: clumps with dark gaps between them.
Shining sentByLeaves(BodyPoint input) {
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;
    // Nothing finer than a few pixels, because the slope is taken between pixels.
    float pixel_size = far * frame.tan_y * 8 / frame.drawn.y;

    float3 normal = normalize(input.normal);
    float2 aside = normalize(float2(-normal.z, normal.x) + 1e-4);
    float from_side = softNoise(float2(dot(input.on_body.xz, aside), input.on_body.y) * 1.1, pixel_size * 1.1);
    float from_above = softNoise(input.on_body.xz * 1.1, pixel_size * 1.1);
    float clumps = lerp(from_side, from_above, normal.y * normal.y);
    // Within the crown it is nearly dark.
    float shown = lerp(0.3, 1, sqrt(input.rim));

    // Where one looks past the crown, there are only single clumps in front of the sky.
    float past = 1 - abs(dot(normal, to_eye));
    if (input.rim > 0 && clumps < lerp(-0.4, 0.62, past * input.rim)) discard;
    normal = bumped(input.world, normal, clumps * 0.4 * input.rim);
    float gaps = lerp(0.15, 1.15, smoothstep(0.25, 0.65, clumps));

    // Leaves turn to every side, so some of them always face the sun, and some are lit from behind.
    float facing = dot(normal, frame.sun_direction);
    float3 through = throughLeaf(input.color);
    float3 from_sun = input.color * (0.12 + 0.6 * saturate(facing)) + through * (0.08 + 0.1 * saturate(1 - abs(facing)));
    float3 light = from_sun * input.sun * frame.sun_light + (input.color + through * 0.5) * input.around;
    // It knows how open it is.
    return sending(light * gaps * shown, normal, 0, movedFrom(input.before, input.world));
}
