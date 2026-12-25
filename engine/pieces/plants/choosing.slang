// Which plants can be seen, how many of their leaves are drawn, and how large.
__exported import plants.herbs;
__exported import plants.trees;
__exported import seeing;

/// Puts so many bunches of one thing into the list of what is drawn.
void addBunches(uint drawn, uint of, uint count) {
    if (count == 0) return;
    uint first;
    InterlockedAdd(chosen.draws[drawn].count, count, first);
    uint begin = chosen.parts[drawn];
    uint room = chosen.parts[drawn + 1] - begin;
    for (uint i = 0; i < count && first + i < room; i++) chosen.bunches[begin + first + i] = of | i << 20;
}

/// Before the list of tiles are the groups to run for them, and how many trees were chosen.
static const uint trees_chosen = 3;
static const uint first_tile = 4;

/// They are only in the picture.
static bool has_blades = !is_shadow && plants.side > 0;

void forgetChosen() {
    chosen.tiles[0] = 0;
    chosen.tiles[1] = 1;
    chosen.tiles[2] = 1;
    chosen.tiles[trees_chosen] = 0;
    if (has_blades) {
        plants.sown[0] = 0;
        plants.sown[1] = 1;
        plants.sown[2] = 1;
        plants.sown[near_blades] = 0;
        plants.sown[far_blades] = 0;
        plants.sown[near_stalks] = 0;
    }
    for (uint i = 0; i < drawn_count; i++) {
        chosen.draws[i].count = 0;
        chosen.draws[i].first = chosen.parts[i];
    }
}

/// No more groups run than there was room for.
void limitSown() {
    plants.sown[3] = plants.sown[0];
    plants.sown[0] = min(plants.sown[0], most_sown);
}

/// No more is drawn than there was room for.
void limitChosen() {
    if (has_blades) {
        chosen.draws[blades_near].count = (min(plants.sown[near_blades], most_near_blades) + bunch - 1) / bunch;
        chosen.draws[blades_far].count = (min(plants.sown[far_blades], most_far_blades) + bunch - 1) / bunch;
        chosen.draws[stalks].count = (min(plants.sown[near_stalks], most_stalks) + bunch - 1) / bunch;
        shareRoom();
    }
    for (uint i = leaves_near; i < drawn_count; i++) chosen.draws[i].count = min(chosen.draws[i].count, chosen.parts[i + 1] - chosen.parts[i]);
}

static const uint most_far_blades = most_blades - most_near_blades - most_stalks;

/// The next picture gets as many blades as there is room for.
void shareRoom() {
    float full = max(plants.sown[near_blades] / float(most_near_blades), plants.sown[far_blades] / float(most_far_blades));
    float now = shareOfBlades();
    float best = min(1, now * 0.95 / max(full, 0.01));
    plants.sown[blades_share] = asuint(best < now ? best : lerp(now, best, 0.1));
}

/// Blade `number` of a bunch, if it can be seen.
void chooseBlade(uint bunch_at, uint number) {
    if (bunch_at >= most_sown) return;
    uint packed = plants.sown[first_sown + bunch_at];
    bool is_far = (packed >> 16 & 1) != 0;
    Sprout sprout = sproutAt(plants.corner + int2(packed & 255, packed >> 8 & 255), (packed >> 20) * bunch + number);
    if (sprout.length < 0.01 || !isSeen(sprout.root + float3(0, 0.5 * sprout.length, 0), sprout.length)) return;

    bool is_stalk = !is_far && plants.herbs[sprout.herb].stalks > 0;
    uint place;
    InterlockedAdd(plants.sown[is_far ? far_blades : is_stalk ? near_stalks : near_blades], 1, place);
    if (place >= (is_far ? most_far_blades : is_stalk ? most_stalks : most_near_blades)) return;
    plants.blades[is_far ? most_blades - 1 - place : is_stalk ? most_near_blades + place : place] = bladeOf(sprout);
}

/// `in_near` counts the squares around the eye.
void chooseSquare(uint2 in_near) {
    int2 at = plants.corner + int2(in_near);
    bool is_bare = squareAt(at).w == 0 && squareAt(at + int2(1, 0)).w == 0 && squareAt(at - int2(1, 0)).w == 0 && squareAt(at + int2(0, 1)).w == 0
        && squareAt(at - int2(0, 1)).w == 0;
    if (is_bare) return;

    float2 place = (at + 0.5) * square;
    float3 middle = float3(place.x, groundAt(place).height + 0.4, place.y);
    static const float radius = square * 0.9;
    float far = max(0, length(middle - frame.eye) - radius);
    if (far > frame.blades_end || !isSeen(middle, radius)) return;

    float ridge = 0;
    float most_facing = -1;
    for (int i = 0; i < 9; i++) {
        float2 there = (at + float2(i % 3, i / 3) / 2) * square;
        Ground ground = groundAt(there);
        float3 on_ground = float3(there.x, ground.height, there.y);
        ridge = max(ridge, ridgeAt(on_ground));
        most_facing = max(most_facing, dot(groundNormal(ground.slope), normalize(frame.eye - on_ground)));
    }
    // The ground itself hides what grows behind a hill.
    if (far > 15 && most_facing < -0.1) return;

    static const float detailed = 14;
    uint count = uint(ceil(bladesAt(far, ridge) / bunch));
    uint first;
    InterlockedAdd(plants.sown[0], count, first);
    uint of = in_near.x | in_near.y << 8 | uint(far >= detailed) << 16;
    for (uint i = 0; i < count && first + i < most_sown; i++) plants.sown[first_sown + first + i] = of | i << 20;
}

/// Tiles around the eye, the nearest first, so that they hide the others.
int2 aroundEye(uint number) {
    int ring = int(ceil((sqrt(number + 1.0) - 1) * 0.5));
    if (ring == 0) return 0;
    int in_ring = int(number) - (2 * ring - 1) * (2 * ring - 1);
    int side = in_ring / (2 * ring);
    int along = in_ring - side * 2 * ring - ring;
    if (side == 0) return int2(along, -ring);
    if (side == 1) return int2(ring, along);
    if (side == 2) return int2(-along, ring);
    return int2(-ring, -along);
}

void chooseTile(uint number) {
    static const float wide = tile_squares * square;
    int2 tile = int2(floor(frame.eye.xz / wide)) + aroundEye(number);
    int half_count = int(plants.side / tile_squares / 2);
    if (any(tile < -half_count) || any(tile >= half_count)) return;

    float low = 1e9;
    float high = -1e9;
    for (int i = 0; i < 25; i++) {
        float height = groundAt((tile + float2(i % 5, i / 5) / 4) * wide).height;
        low = min(low, height);
        high = max(high, height);
    }
    high += plants.highest;
    float3 middle = float3((tile.x + 0.5) * wide, (low + high) * 0.5, (tile.y + 0.5) * wide);
    if (!isSeen(middle, length(float3(wide, high - low, wide)) * 0.5)) return;

    uint place;
    InterlockedAdd(chosen.tiles[0], 1, place);
    chosen.tiles[first_tile + place] = uint(tile.x + half_count) | uint(tile.y + half_count) << 16;
}

/// Where neighbours of a tree stand, which are about as high or higher.
struct Neighbours {
    /// From 0 to 1.
    float crowded;
    /// Toward the side with fewer of them, and the longer the fewer.
    float2 room;
};

Neighbours neighboursOf(int2 at, float height) {
    float2 toward = 0;
    float count = 0;
    for (int i = 0; i < 25; i++) {
        int2 way = (int2(i % 5, i / 5) - 2) * 2;
        uint4 other = squareAt(at + way);
        if (all(way == 0) || !isTree(other)) continue;
        float higher = plants.kinds[other.x - 1].height * other.y / float(size_parts) / height;
        float counts = saturate(higher * 2 - 0.8);
        count += counts;
        toward += normalize(float2(way)) * counts;
    }
    return { saturate(count / 11), -toward / max(count, 1) };
}

/// All crowns that reach over a square, as one box, in metres above its ground.
Roof crownsOver(int2 at) {
    float2 middle = (at + 0.5) * square;
    Roof roof = { 1e9, 0, 0, 0 };
    float most = 0;
    for (int i = 0; i < 25; i++) {
        int2 there = at + int2(i % 5, i / 5) - 2;
        uint4 grows = squareAt(there);
        if (!isTree(grows)) continue;

        Planted planted = plantedIn(there, grows);
        Kind kind = plants.kinds[planted.kind];
        // From the middle of the crown, 0, to its rim, 1.
        float aside = length(planted.at - middle) / (kind.reach * planted.size * 0.8 + square * 0.4);
        if (aside >= 1) continue;

        float round = sqrt(1 - aside * aside);
        float height = kind.height * planted.size;
        float low = max(kind.leaves_from * planted.size, height * 0.45 * neighboursOf(there, height).crowded);
        roof.low = min(roof.low, lerp((low + height) * 0.5, low, round));
        roof.high = max(roof.high, lerp((low + height) * 0.5, height, round));
        roof.dense = max(roof.dense, kind.dense / planted.size);
        if (round * height > most) {
            most = round * height;
            roof.kind = planted.kind;
        }
    }
    return roof;
}

/// The numbers of `Stand`.
static const uint alone = 0, edge = 1, inside = 2;

struct Standing {
    uint stand;
    float2 room;
};

Standing standingAmong(Neighbours neighbours) {
    return { neighbours.crowded < 0.4 ? alone : length(neighbours.room) > 0.28 ? edge : inside, neighbours.room };
}

/// Picks a model that grew where it was as crowded, and turns its open side toward the light.
Model modelFor(Planted planted, Kind kind, Standing standing, inout Tree tree) {
    uint stand = standing.stand;
    uint looks = uint(planted.pick * kind.models_each * 2);
    tree.model = stand * kind.models_each + looks / 2;
    tree.mirrored = looks % 2 == 0 ? 1 : -1;
    tree.wide = stand == alone ? 1 : stand == edge ? 0.85 : 0.7;
    if (stand == edge) {
        float2 aside = planted.turn * 0.3;
        tree.turn = normalize(normalize(standing.room) + aside);
    }
    return kind.models[tree.model];
}

/// How many of the sticks are thicker than this. The thickest come first.
uint sticksOver(float radius, Model model) {
    uint low = 0;
    uint high = model.stick_count;
    while (low < high) {
        uint half = (low + high) / 2;
        if (model.sticks[half].from_radius > radius) low = half + 1;
        else high = half;
    }
    return low;
}

/// From afar some trees stand for all, and are wider for it. False for those that are left out.
bool staysAfar(inout Tree tree, float rank, float crown_pixels) {
    static const float smallest_crown = 9;
    float stays = saturate(crown_pixels * crown_pixels / (smallest_crown * smallest_crown));
    if (rank >= stays) return false;

    // They stand unevenly, so they have to cover a little more to leave no gaps.
    tree.wide *= lerp(1.4, 1, stays) / sqrt(stays);
    // Whoever is left out next is already shrinking.
    if (stays < 1) tree.size *= saturate((stays - rank) / (0.2 * stays));
    return true;
}

/// How long an oval leaf with the same area would be.
float leafSize(Kind kind) {
    return sqrt(kind.leaf_length * kind.leaf_width * 1.5);
}

/// How many leaves a tree shows, how much larger they are, and how much of it is its body.
void chooseLeaves(inout Tree tree, Kind kind, Model model, float pixel, float crown_pixels) {
    // Smaller than this a leaf is never drawn. There are fewer instead. A shadow needs only enough of them to be closed.
    // A young tree has fewer leaves too, and not smaller ones.
    float leaf_pixels = leafSize(kind) / (pixel * tree.size);
    // A crown that is large on the screen shows what it is made of, and so does a bush with large leaves.
    float rim = min(smoothstep(130, 50, model.height / pixel), smoothstep(3, 0.7, leaf_pixels));
    float smallest = is_shadow ? 9 : lerp(6.6, 4, rim);
    // The spots of light below a tree are soft, so fewer leaves can make them.
    tree.larger = max(is_shadow ? 1.6 : 1, smallest / leaf_pixels) / tree.size;
    tree.body = smoothstep(5, 2.5, leaf_pixels) + rim;

    // The body stands for the leaves within it, and for the smallest trees also for those on its rim.
    float on_rim = tree.body < 1 ? lerp(1, 0.55, tree.body) : lerp(0.55, is_shadow ? 0 : 0.35, rim);
    float all_leaves = model.spray_count * kind.together * (is_shadow ? 0.5 : 1);
    tree.leaves = all_leaves / (tree.larger * tree.larger) * on_rim * saturate(crown_pixels / 12 - 1);
}

/// `counted` is its number among the kinds of rocks.
void chooseStone(int2 at, uint4 grows, uint counted) {
    Planted planted = plantedIn(at, grows);
    Stone stone = plants.stones[counted];
    Tree tree = {};
    tree.at = float3(planted.at.x, groundAt(planted.at).height, planted.at.y);
    tree.size = planted.size;
    tree.kind = counted;
    float radius = max(stone.width * 0.5, stone.height) * planted.size;
    if (!isSeen(tree.at, radius)) return;

    float pixels = radius * 2 / pixelAt(max(length(tree.at - frame.eye) - radius, 0.3));
    if (pixels < 3) return;

    uint number;
    InterlockedAdd(chosen.tiles[trees_chosen], 1, number);
    if (number >= chosen.tree_room) return;
    chosen.trees[number] = tree;
    addBunches(pixels > 90 && !is_shadow ? stones_near : stones_far, number, 1);
}

struct Extent {
    float3 middle;
    float radius;
};

Extent extentOf(Planted planted) {
    Kind kind = plants.kinds[planted.kind];
    return { planted.foot + float3(0, kind.height * 0.5 * planted.size, 0), length(float2(kind.reach, kind.height * 0.5)) * planted.size };
}

bool isPlantedSeen(Planted planted) {
    Extent extent = extentOf(planted);
    return isSeen(extent.middle, extent.radius);
}

void chooseGrown(Planted planted, Standing standing) {
    Kind kind = plants.kinds[planted.kind];
    Tree tree;
    tree.at = planted.foot;
    tree.size = planted.size;
    tree.turn = planted.turn;
    tree.kind = planted.kind;
    Model model = modelFor(planted, kind, standing, tree);

    Extent extent = extentOf(planted);
    tree.far = max(length(extent.middle - frame.eye) - extent.radius * 0.3, 0.3);
    float pixel = pixelAt(tree.far) / planted.size;
    float crown_pixels = model.reach * 2 / pixel;
    if (!staysAfar(tree, planted.rank, crown_pixels)) return;
    chooseLeaves(tree, kind, model, pixel, crown_pixels);

    uint number;
    InterlockedAdd(chosen.tiles[trees_chosen], 1, number);
    if (number >= chosen.tree_room) return;
    chosen.trees[number] = tree;

    if (tree.body > 0) addBunches(crown_pixels > 70 ? bodies_fine : crown_pixels > 16 ? bodies_middle : bodies_coarse, number, 1);

    bool is_detailed = pixel * 11 < kind.leaf_length && !is_shadow;
    if (tree.leaves > 60) addBunches(is_detailed ? leaves_near : leaves_middle, number, uint(ceil(tree.leaves / bunch)));
    else addBunches(leaves_far, number, uint(ceil(tree.leaves / small_bunch)));

    if (crown_pixels < 12) return;
    uint sticks = sticksOver(pixel * (is_shadow ? 1 : 0.5), model);
    bool is_near = tree.far < 25 && !is_shadow;
    uint round = is_near ? min(sticks, most_round_sticks) : 0;
    addBunches(sticks_round, number, (round + round_sticks - 1) / round_sticks);
    if (sticks > round) addBunches(sticks_thin, number, (sticks + thin_sticks - 1) / thin_sticks);
}

void chooseTree(int2 at) {
    uint4 grows = squareAt(at);
    if (grows.x > most_kinds) return chooseStone(at, grows, grows.x - most_kinds - 1);
    if (grows.x == 0) return;

    Planted planted = plantedIn(at, grows);
    planted.foot = float3(planted.at.x, groundAt(planted.at).height - 0.05, planted.at.y);
    if (!isPlantedSeen(planted)) return;
    chooseGrown(planted, standingAmong(neighboursOf(at, plants.kinds[planted.kind].height * planted.size)));
}

/// Plant `number` of those that a map puts somewhere.
void choosePlaced(uint number) {
    Placed placed = plants.placed[number];
    // Neighbours come one after the other, and with steps of the golden ratio none looks like the one before it.
    float pick = frac(number * 0.618034);
    float rank = uneven(uint3(number, 0, 22)).x;
    Planted planted = { placed.foot.xz, placed.foot, placed.turn, placed.size, placed.kind, pick, rank };
    if (!isPlantedSeen(planted)) return;
    chooseGrown(planted, { placed.stand, placed.room });
}
