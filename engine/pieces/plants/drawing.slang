// Everything that the GPU does with plants: it chooses which can be seen, and draws them.
import plants.choosing;

[shader("compute")] [numthreads(1, 1, 1)]
void beginChoosing() {
    forgetChosen();
}

[shader("compute")] [numthreads(8, 8, 1)]
void chooseBlades(uint3 id : SV_DispatchThreadID) {
    if (all(id.xy < near_squares)) chooseBladesIn(id.xy);
}

[shader("compute")] [numthreads(64, 1, 1)]
void chooseTiles(uint3 id : SV_DispatchThreadID) {
    chooseTile(id.x);
}

[shader("compute")] [numthreads(tile_squares, tile_squares, 1)]
void chooseTrees(uint3 group : SV_GroupID, uint3 id : SV_GroupThreadID) {
    uint packed = chosen.tiles[first_tile + group.x];
    int2 tile = int2(packed & 65535, packed >> 16) - int(plants.side / tile_squares / 2);
    chooseTree(tile * tile_squares + int2(id.xy));
}

[shader("compute")] [numthreads(1, 1, 1)]
void endChoosing() {
    limitChosen();
}

/// `numbers.y` is one of `Drawn`.
static uint pieces = numbers.y == blades_near || numbers.y == leaves_near ? pieces_near : pieces_far;
static uint strip_corners = pieces * 2 + 1;

[shader("vertex")]
BladePoint bladeVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    uint packed = chosen.bunches[which];
    int2 at = plants.corner + int2(packed & 255, packed >> 8 & 255);
    uint index = (packed >> 20) * bunch + vertex / strip_corners;
    return pointOf(bladeAt(at, index), onStrip(vertex % strip_corners, pieces));
}

[shader("fragment")]
Told bladePixel(BladePoint input) {
    return told(bladeSeen(input));
}

/// Which leaf of its tree a corner belongs to.
uint leafOf(uint vertex, uint packed) {
    return (packed >> 20) * (numbers.y == leaves_far ? small_bunch : bunch) + vertex / strip_corners;
}

[shader("vertex")]
LeafPoint leafVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    uint packed = chosen.bunches[which];
    return leafPoint(chosen.trees[packed & 0xfffff], leafOf(vertex, packed), onStrip(vertex % strip_corners, pieces));
}

[shader("vertex")]
float4 leafShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    uint packed = chosen.bunches[which];
    Tree tree = chosen.trees[packed & 0xfffff];
    Kind kind = plants.kinds[tree.kind];
    OnTree point = leafAt(tree, kind, kind.models[tree.model], leafOf(vertex, packed), onStrip(vertex % strip_corners, pieces));
    return mul(frame.sun, float4(placeOn(tree, swayed(tree, kind, point.at)), 1));
}

[shader("fragment")]
Told leafPixel(LeafPoint input) {
    return told(leafSeen(input));
}

static uint sides = numbers.y == sticks_round ? round_sides : thin_sides;
static uint stick_corners = (sides + 1) * 2;

/// Sticks that a tree does not have fall together to nothing.
StickPoint stickOf(uint vertex, uint which) {
    uint packed = chosen.bunches[which];
    Tree tree = chosen.trees[packed & 0xfffff];
    uint index = (packed >> 20) * (numbers.y == sticks_round ? round_sticks : thin_sticks) + vertex / stick_corners;
    uint count = plants.kinds[tree.kind].models[tree.model].stick_count;
    return stickPoint(tree, min(index, count - 1), index < count ? vertex % stick_corners : 0, sides);
}

[shader("vertex")]
StickPoint stickVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    return stickOf(vertex, which);
}

[shader("vertex")]
float4 stickShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    return mul(frame.sun, float4(stickOf(vertex, which).world, 1));
}

[shader("fragment")]
Told stickPixel(StickPoint input) {
    return told(barkSeen(input));
}
