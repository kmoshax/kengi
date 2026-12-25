// Rocks, from a boulder to what one can lift. Each is a ball from which a few flat pieces broke off, and water rounded its edges. A formula
// says how far it reaches in every direction, so a rock has no shape in memory, no two are alike, and its sides are as fine as the screen.
import materials;
import heights;
__exported import plants.squares;

/// One that was chosen.
struct Rock {
    Stone stone;
    float3 middle;
    /// From the middle to where its ball ends.
    float3 reach;
    int2 square_at;
};

Rock rockOf(Tree chosen_one) {
    Rock rock;
    rock.stone = plants.stones[chosen_one.kind];
    rock.reach = float3(rock.stone.width * 0.5, rock.stone.height * (1 - stone_sunk), rock.stone.width * 0.5) * chosen_one.size;
    rock.middle = chosen_one.at + float3(0, rock.stone.height * stone_sunk * chosen_one.size, 0);
    rock.square_at = int2(floor(chosen_one.at.xz / square));
    return rock;
}

/// A side that broke off: where it faces, and how far it is from the middle. `sideOf` in stones.zig does the same.
float4 brokenSide(int2 square_at, uint number) {
    float3 own = uneven(uint3(square_at, 100 + number));
    float up = 1 - (2 * number + 1) / float(stone_sides);
    float turn = number * 2.39996 + own.y * 6.283 / stone_sides;
    float3 way = float3(cos(turn) * sqrt(1 - up * up), up, sin(turn) * sqrt(1 - up * up));
    return float4(normalize(way + (own - 0.5) * 0.9), lerp(0.45, 0.95, own.z));
}

/// The surface is where this is 1. It grows evenly from the middle outward, and `slope` is the way in which it grows fastest.
float outwardness(Rock rock, float3 at, out float3 slope) {
    float sharp = lerp(30, 4, rock.stone.worn);
    float sum = pow(length(at), sharp);
    slope = sum / dot(at, at) * at;
    for (uint i = 0; i < stone_sides; i++) {
        float4 side = brokenSide(rock.square_at, i);
        float far = dot(side.xyz, at) / side.w;
        if (far <= 0) continue;
        float more = pow(far, sharp);
        sum += more;
        slope += more / far * side.xyz / side.w;
    }
    return pow(sum, 1 / sharp);
}

/// Corners lie in a grid that is folded around the ball like the paper around an octahedron.
float3 wayOnGrid(uint corner, uint pieces) {
    float2 flat = float2(corner % (pieces + 1), corner / (pieces + 1)) / pieces * 2 - 1;
    float3 way = float3(flat.x, 1 - abs(flat.x) - abs(flat.y), flat.y);
    if (way.y < 0) way.xz = (1 - abs(way.zx)) * select(way.xz < 0, -1.0, 1.0);
    return normalize(way);
}

float3 onRock(Rock rock, uint corner, uint pieces) {
    float3 way = wayOnGrid(corner, pieces);
    float3 slope;
    return way / outwardness(rock, way, slope);
}

struct StonePoint {
    float4 place : SV_Position;
    float3 world : WORLD;
    float3 on_stone : ON_STONE;
    nointerpolation uint which : WHICH;
};

StonePoint stonePoint(Tree chosen_one, uint which, uint corner, uint pieces) {
    Rock rock = rockOf(chosen_one);
    StonePoint output;
    output.on_stone = onRock(rock, corner, pieces);
    output.world = rock.middle + output.on_stone * rock.reach;
    output.place = mul(frame.view, float4(output.world, 1));
    output.which = which;
    return output;
}

float4 stoneColor(Tree chosen_one, StonePoint input) {
    Rock rock = rockOf(chosen_one);
    float3 to_eye = frame.eye - input.world;
    float far = length(to_eye);
    to_eye /= far;

    // Only the direction counts. At the edge of a small rock the place itself may be read far outside of it.
    float3 slope;
    outwardness(rock, normalize(input.on_stone), slope);
    float3 normal = normalize(slope / rock.reach);
    Look look = materialAt(rock.stone.material, placeHere(input.world, normal));

    // Little light comes to where it goes into the ground.
    float above = (input.world.y - chosen_one.at.y) / (rock.stone.height * chosen_one.size);
    float open = look.shade * lerp(0.4, 1, saturate(above * 2.5));
    float facing = saturate(dot(look.normal, frame.sun_direction));
    float sun = facing > 0 && dot(normal, frame.sun_direction) > 0 ? facing * sunlit(input.world, normal, input.place.xy) : 0;
    float3 light = frame.sun_light * sun + lamplight(input.world, look.normal) + bounced(input.world, look.normal) * open;
    return float4(hazy(look.surface.color * light, -to_eye, far), 1);
}
