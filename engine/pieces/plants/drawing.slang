// Everything that the GPU does with plants: it chooses which can be seen, and draws them.
import light;
import plants.choosing;
import plants.stones;

[shader("compute")] [numthreads(8, 8, 1)]
void lightHerbs(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy > near_squares)) return;

    float2 place = (plants.corner + int2(id.xy)) * square;
    Ground ground = groundAt(place);
    float3 position = float3(place.x, ground.height + 0.5, place.y);
    plants.lights[id.y * (near_squares + 1) + id.x].color = bounced(position, groundNormal(ground.slope));
}

[shader("compute")] [numthreads(8, 8, 1)]
void growPatches(uint3 id : SV_DispatchThreadID) {
    plants.patches[id.y * near_patches + id.x] = patchFor(first_patch + int2(id.xy));
}

/// Once, when something was sown.
[shader("compute")] [numthreads(8, 8, 1)]
void coverSquares(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy >= plants.side)) return;
    int2 at = int2(id.xy) - int(plants.side / 2);
    Roof roof = crownsOver(at);
    float ground = groundAt((at + 0.5) * square).height;
    roof.low += ground;
    roof.high += ground;
    plants.roofs[id.y * plants.side + id.x] = packedRoof(roof);
}

[shader("compute")] [numthreads(1, 1, 1)]
void beginChoosing() {
    forgetChosen();
}

[shader("compute")] [numthreads(8, 8, 1)]
void chooseSquares(uint3 id : SV_DispatchThreadID) {
    if (all(id.xy < near_squares)) chooseSquare(id.xy);
}

[shader("compute")] [numthreads(1, 1, 1)]
void endSowing() {
    limitSown();
}

[shader("compute")] [numthreads(bunch, 1, 1)]
void chooseBlades(uint3 group : SV_GroupID, uint3 id : SV_GroupThreadID) {
    chooseBlade(group.x, id.x);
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

[shader("compute")] [numthreads(64, 1, 1)]
void choosePlacedOnes(uint3 id : SV_DispatchThreadID) {
    if (id.x < numbers.x) choosePlaced(id.x);
}

[shader("compute")] [numthreads(1, 1, 1)]
void endChoosing() {
    limitChosen();
}

/// Outside of every picture.
static const float4 nowhere = float4(2, 2, 2, 1);

/// `numbers.y` is one of `Drawn`.
static uint pieces = numbers.y == blades_near || numbers.y == stalks || numbers.y == leaves_near ? pieces_near : pieces_far;
static uint strip_corners = pieces * 2 + 1;

[shader("vertex")]
BladePoint bladeVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    uint index = which * bunch + vertex / strip_corners;
    bool is_far = numbers.y == blades_far;
    // The last bunch is not full.
    bool is_there = index < plants.sown[is_far ? far_blades : near_blades];
    return pointOf(plants.blades[is_far ? most_blades - 1 - index : index], onStrip(is_there ? vertex % strip_corners : 0, pieces), false);
}

[shader("vertex")]
StalkPoint stalkVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    uint index = which * bunch + vertex / strip_corners;
    if (index >= plants.sown[near_stalks]) {
        StalkPoint nothing = {};
        nothing.blade.place = nowhere;
        return nothing;
    }
    return stalkPoint(plants.blades[most_near_blades + index], onStrip(vertex % strip_corners, pieces));
}

[shader("fragment")]
float4 stalkPixel(StalkPoint input, out uint samples : SV_Coverage) : SV_Target {
    return stalkColor(input, samples);
}

[shader("fragment")]
float4 bladePixel(BladePoint input) : SV_Target {
    return bladeColor(input);
}

static bool is_near_leaf = numbers.y == leaves_near;
static uint leaf_corners = is_near_leaf ? strip_corners : diamond_corners;

/// Which leaf of its tree a corner belongs to.
uint leafOf(uint vertex, uint packed) {
    return (packed >> 20) * (numbers.y == leaves_far ? small_bunch : bunch) + vertex / leaf_corners;
}

OnStrip onLeaf(uint vertex) {
    uint corner = vertex % leaf_corners;
    return is_near_leaf ? onStrip(corner, pieces) : onDiamond(corner);
}

/// Much cheaper than to find out where its corners are.
bool isLeafSeen(Tree tree, uint index) {
    if (index >= tree.leaves) return false;

    Kind kind = plants.kinds[tree.kind];
    Model model = kind.models[tree.model];
    static const float most_swaying = 0.4;
    return isSeen(placeOn(tree, model.sprays[index % model.spray_count].at), kind.leaf_length * tree.larger * tree.size * 2 + most_swaying);
}

LeafPoint leafCornerOf(uint vertex, uint which) {
    uint packed = chosen.bunches[which];
    Tree tree = chosen.trees[packed & 0xfffff];
    uint leaf = leafOf(vertex, packed);
    if (!isLeafSeen(tree, leaf)) {
        LeafPoint nothing = {};
        nothing.place = nowhere;
        return nothing;
    }
    return leafPoint(tree, leaf, onLeaf(vertex), is_near_leaf);
}

[shader("vertex")]
LeafPoint nearLeafVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    return leafCornerOf(vertex, which);
}

/// Farther away a leaf has only a few pixels, so its corners are enough to light it.
struct LitPoint {
    float4 place : SV_Position;
    centroid float3 color : COLOR;
};

[shader("vertex")]
LitPoint leafVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    LeafPoint leaf = leafCornerOf(vertex, which);
    if (all(leaf.place == nowhere)) return { nowhere, 0 };
    return { leaf.place, leafColor(leaf, leaf.color).rgb };
}

[shader("vertex")]
float4 leafShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    uint packed = chosen.bunches[which];
    Tree tree = chosen.trees[packed & 0xfffff];
    uint leaf = leafOf(vertex, packed);
    if (!isLeafSeen(tree, leaf)) return nowhere;

    Kind kind = plants.kinds[tree.kind];
    OnTree point = leafCorner(tree, kind, kind.models[tree.model], leaf, onLeaf(vertex), false);
    return inShadowMap(placeOn(tree, swayed(tree, kind, point.at)));
}

[shader("fragment")]
float4 leafPixel(LitPoint input) : SV_Target {
    return float4(input.color, 1);
}

[shader("fragment")]
float4 nearLeafPixel(LeafPoint input, out uint samples : SV_Coverage) : SV_Target {
    return nearLeafColor(input, samples);
}

Tree treeOf(uint which) {
    return chosen.trees[chosen.bunches[which] & 0xfffff];
}

[shader("vertex")]
BodyPoint bodyVertex(uint corner : SV_VertexID, uint which : SV_VulkanInstanceID) {
    return bodyPoint(treeOf(which), corner);
}

[shader("vertex")]
float4 bodyShadowVertex(uint corner : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    Tree tree = treeOf(which);
    Kind kind = plants.kinds[tree.kind];
    return inShadowMap(placeOn(tree, swayed(tree, kind, bodyAt(tree, kind.models[tree.model], corner))));
}

[shader("fragment")]
float4 bodyPixel(BodyPoint input) : SV_Target {
    return bodyColor(input);
}

static uint stick_sides = numbers.y == sticks_round ? round_sides : thin_sides;
static uint stick_corners = (stick_sides + 1) * 2;

/// Sticks that a tree does not have fall together to nothing.
StickPoint stickOf(uint vertex, uint which) {
    uint packed = chosen.bunches[which];
    Tree tree = chosen.trees[packed & 0xfffff];
    uint index = (packed >> 20) * (numbers.y == sticks_round ? round_sticks : thin_sticks) + vertex / stick_corners;
    uint count = plants.kinds[tree.kind].models[tree.model].stick_count;
    return stickPoint(tree, min(index, count - 1), index < count ? vertex % stick_corners : 0, stick_sides);
}

[shader("vertex")]
StickPoint stickVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) {
    return stickOf(vertex, which);
}

[shader("vertex")]
float4 stickShadowVertex(uint vertex : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    return inShadowMap(stickOf(vertex, which).world);
}

[shader("fragment")]
float4 stickPixel(StickPoint input) : SV_Target {
    return barkColor(input);
}

static uint stone_pieces = numbers.y == stones_near ? stone_pieces_near : stone_pieces_far;

[shader("vertex")]
StonePoint stoneVertex(uint corner : SV_VertexID, uint which : SV_VulkanInstanceID) {
    return stonePoint(treeOf(which), which, corner, stone_pieces);
}

[shader("vertex")]
float4 stoneShadowVertex(uint corner : SV_VertexID, uint which : SV_VulkanInstanceID) : SV_Position {
    Rock rock = rockOf(treeOf(which));
    return inShadowMap(rock.middle + onRock(rock, corner, stone_pieces) * rock.reach);
}

[shader("fragment")]
float4 stonePixel(StonePoint input) : SV_Target {
    return stoneColor(treeOf(input.which), input);
}
