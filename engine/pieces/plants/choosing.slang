// Which plants can be seen, how many of their leaves are drawn, and how large.
__exported import plants.herbs;
__exported import plants.trees;

static bool is_shadow = numbers.x > 0;

/// Whether anything of a ball is in the picture, or its shadow in the shadow map.
bool isSeen(float3 middle, float radius) {
    if (is_shadow) {
        float4x4 sun = frame.suns[numbers.x - 1];
        float2 place = mul(sun, float4(middle, 1)).xy;
        return all(abs(place) < 1 + radius * length(sun[0].xyz));
    }
    float3 way = middle - frame.eye;
    float ahead = dot(way, frame.forward);
    float aside = abs(dot(way, frame.right));
    float above = abs(dot(way, frame.up));
    return ahead > -radius && aside <= ahead * frame.tan_x + radius * sqrt(1 + frame.tan_x * frame.tan_x)
        && above <= ahead * frame.tan_y + radius * sqrt(1 + frame.tan_y * frame.tan_y);
}

/// Metres that a pixel shows so far away. A texel of a shadow map shows the same everywhere.
float pixelAt(float far) {
    if (is_shadow) return 2 * frame.shadow_texel / length(frame.suns[numbers.x - 1][0].xyz);
    return far * frame.tan_y * 2 / frame.drawn.y;
}

/// Puts so many bunches of one thing into the list of what is drawn.
void addBunches(uint drawn, uint of, uint count) {
    if (count == 0) return;
    uint first;
    InterlockedAdd(chosen.draws[drawn].count, count, first);
    for (uint i = 0; i < count && first + i < chosen.bunch_room; i++) chosen.bunches[drawn * chosen.bunch_room + first + i] = of | i << 20;
}

/// Before the list of tiles are the groups to run for them, and how many trees were chosen.
static const uint trees_chosen = 3;
static const uint first_tile = 4;

void forgetChosen() {
    chosen.tiles[0] = 0;
    chosen.tiles[1] = 1;
    chosen.tiles[2] = 1;
    chosen.tiles[trees_chosen] = 0;
    for (uint i = 0; i < drawn_count; i++) {
        chosen.draws[i].count = 0;
        chosen.draws[i].first = i * chosen.bunch_room;
    }
}

/// No more is drawn than there was room for.
void limitChosen() {
    for (uint i = 0; i < drawn_count; i++) chosen.draws[i].count = min(chosen.draws[i].count, chosen.bunch_room);
}

/// `in_near` counts the squares around the eye.
void chooseBladesIn(uint2 in_near) {
    int2 at = plants.corner + int2(in_near);
    bool is_bare = squareAt(at).w == 0 && squareAt(at + int2(1, 0)).w == 0 && squareAt(at - int2(1, 0)).w == 0 && squareAt(at + int2(0, 1)).w == 0
        && squareAt(at - int2(0, 1)).w == 0;
    if (is_bare) return;

    float2 place = (at + 0.5) * square;
    float3 middle = float3(place.x, groundAt(place).height + 0.4, place.y);
    static const float radius = square * 0.9;
    float far = max(0, length(middle - frame.eye) - radius);
    if (far > frame.blades_end || !isSeen(middle, radius)) return;

    static const float detailed = 14;
    addBunches(far < detailed ? blades_near : blades_far, in_near.x | in_near.y << 8, uint(ceil(bladesAt(far) / bunch)));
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

/// How crowded a tree stands, from 0 to 1, and on which side there is more room.
void lookAround(int2 at, inout Tree tree) {
    float2 toward = 0;
    float count = 0;
    for (int i = 0; i < 25; i++) {
        int2 way = int2(i % 5, i / 5) - 2;
        if (all(way == 0) || squareAt(at + way * 2).x == 0) continue;
        count++;
        toward += normalize(float2(way));
    }
    tree.crowded = saturate(count / 11);
    tree.room = -toward / max(count, 1);
    tree.narrow = lerp(1, 0.62, tree.crowded);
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

/// How many leaves a tree shows, and how much larger they are. False when nothing of it is left.
bool chooseLeaves(inout Tree tree, Kind kind, Model model, float pixel, float rank) {
    // Smaller than this a leaf is never drawn. There are fewer instead. A shadow needs only enough of them to be closed.
    float smallest = pixel * (is_shadow ? 6 : 4);
    float all_leaves = model.spray_count * kind.together * tree.narrow * tree.narrow * lerp(1, 0.7, tree.crowded) * (is_shadow ? 0.5 : 1);
    tree.larger = max(1, smallest / kind.leaf_length);
    tree.leaves = all_leaves / (tree.larger * tree.larger) * lerp(1, 0.75, saturate(tree.larger * 0.1 - 0.1));

    // When a tree is no more than a few leaves, some trees are left out as well.
    static const float fewest = 3;
    float stays = saturate(tree.leaves / fewest);
    if (rank > stays) return false;
    if (stays < 1) {
        tree.leaves = fewest;
        tree.larger = sqrt(all_leaves / fewest / stays);
    }
    return true;
}

void chooseTree(int2 at) {
    uint4 grows = squareAt(at);
    if (grows.x == 0) return;

    Place place = placeIn(at, grows);
    Kind kind = plants.kinds[place.kind];
    Model model = kind.models[place.model];
    Tree tree;
    tree.at = float3(place.at.x, groundAt(place.at).height - 0.05, place.at.y);
    float3 middle = tree.at + float3(0, model.height * 0.5 * place.size, 0);
    float radius = length(float2(model.reach, model.height * 0.5)) * place.size;
    if (!isSeen(middle, radius)) return;

    tree.far = max(length(middle - frame.eye) - radius * 0.6, 0.3);
    float pixel = pixelAt(tree.far) / place.size;
    lookAround(at, tree);
    if (!chooseLeaves(tree, kind, model, pixel, place.rank)) return;
    tree.size = place.size;
    tree.turn = place.turn;
    tree.kind = place.kind;
    tree.model = place.model;

    uint number;
    InterlockedAdd(chosen.tiles[trees_chosen], 1, number);
    if (number >= chosen.tree_room) return;
    chosen.trees[number] = tree;

    bool is_detailed = pixel * 14 < kind.leaf_length && !is_shadow;
    if (tree.leaves > 60) addBunches(is_detailed ? leaves_near : leaves_middle, number, uint(ceil(tree.leaves / bunch)));
    else addBunches(leaves_far, number, uint(ceil(tree.leaves / small_bunch)));

    uint sticks = sticksOver(pixel * 0.35, model);
    bool is_near = tree.far < 25 && !is_shadow;
    uint round = is_near ? min(sticks, 64) : 0;
    addBunches(sticks_round, number, (round + round_sticks - 1) / round_sticks);
    if (sticks > round) addBunches(sticks_thin, number, (sticks + thin_sticks - 1) / thin_sticks);
}
