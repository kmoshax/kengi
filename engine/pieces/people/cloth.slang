// What people wear: scanned cloth and leather, and hard things on them.
import materials;
import moving;
import people.body;
import seen;

struct ClothPoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 before : BEFORE;
    float3 normal : NORMAL;
    /// In metres along the threads.
    float2 uv : UV;
    /// Where it is on the resting body, so that nothing swims over cloth that moves.
    float3 own : OWN;
    /// How much of the sky a fold or a pocket leaves.
    float open : OPEN;
    nointerpolation uint whose : WHOSE;
};

ClothPoint clothPoint(uint which) {
    Posed point = posed(which, own_joint);
    return { toScreen(point.world), point.world, point.before, point.normal, point.from.uv, point.from.position, fromBytes(point.from.open).w, whose };
}

Material stuffOf(Toon toon) {
    Material stuff = toon.stuff;
    if (isScan(stuff.kind)) stuff.kind += cast.first_scan;
    return stuff;
}

Seen clothSeen(ClothPoint input, bool front) {
    float3 normal = normalize(input.normal) * (front ? 1 : -1);
    Place place = placeHere(input.world, normal);
    place.world = input.own;
    Look look = materialAlong(stuffOf(cast.toons[toon_index]), place, input.uv);

    Seen seen = seenOf(look.surface, look.normal, look.shade * input.open);
    seen.moved = movedFrom(input.before, placeInLight(input.world));
    return seen;
}
