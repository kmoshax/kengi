// What something is made of, seen at one place: a scan of something real, or a surface that is made from numbers. Every piece asks
// here, with a `Material` from its game.
//
// `materialAt` is for whatever has no picture coordinates of its own, such as ground, rocks and walls. `materialAlong` is for
// whatever is wound or laid, such as trunks and planks. `leafAt` is for a sheet of leaves, and `coverAt` for its shadow. Both need
// `samplesOf`.
__exported import scans;
__exported import seen;
import noise;

/// Where a pixel is, and how far the next ones are away.
struct Place {
    float3 world;
    /// The side without its bumps.
    float3 normal;
    float3 to_right;
    float3 to_below;
};

/// What light needs to know.
struct Look {
    Surface surface;
    float3 normal;
    /// How open to the sky it is between its own bumps. Goes into `open` of `Seen`.
    float shade;
    /// From 0, the lowest of this material, to 1, the highest.
    float height;
};

/// Only while drawing pixels.
Place placeHere(float3 world, float3 normal) {
    return { world, normal, ddx(world), ddy(world) };
}

/// Where nothing is known about the pixels beside it.
Place placeOfSize(float3 world, float3 normal, float pixel_size) {
    float3 aside = normalize(abs(normal.y) < 0.9 ? cross(normal, float3(0, 1, 0)) : cross(normal, float3(1, 0, 0)));
    return { world, normal, aside * pixel_size, cross(normal, aside) * pixel_size };
}

float2 turn(float2 vector, float2 by) {
    return float2(by.x * vector.x - by.y * vector.y, by.y * vector.x + by.x * vector.y);
}

/// One way to lay a picture on something. Everything is counted in pictures.
struct Laid {
    float2 uv;
    float2 to_right;
    float2 to_below;

    float4 read(uint picture) {
        return pictures[NonUniformResourceIndex(picture)].SampleGrad(tiled, uv, to_right, to_below);
    }

    Laid moved(float2 away) {
        return { uv + away, to_right, to_below };
    }

    /// By a cosine and a sine.
    Laid turned(float2 by) {
        return { turn(uv, by), turn(to_right, by), turn(to_below, by) };
    }

    /// How many pictures one pixel sees, where it is narrow.
    float narrowSize() {
        return min(length(to_right), length(to_below));
    }
};

/// What the pictures of a scan say.
struct Reading {
    float3 color;
    float height;
    /// How much it rises to the right and up, in metres for each metre.
    float2 slope;
    float rough;
    float shade;

    [mutating] void add(Reading other, float by) {
        color += other.color * by;
        height += other.height * by;
        slope += other.slope * by;
        rough += other.rough * by;
        shade += other.shade * by;
    }
};

Reading nothingRead() {
    return { float3(0), 0, float2(0), 0, 0 };
}

float2 slopeOf(float2 stored) {
    float2 way = stored * (255.0 / 127) - 128.0 / 127;
    return -way / sqrt(max(1 - dot(way, way), 0.04));
}

Reading readScan(Scan scan, Laid laid, float4 color) {
    float2 rest = laid.read(scan.rest).rg;
    return { color.rgb, color.a, slopeOf(laid.read(scan.normal).rg), rest.r, rest.g };
}

/// How far the second of two that lie at the same place has won, for a `share` from 0 to 1. What sticks out shows first, so the edge
/// runs around stones and twigs and not through them.
float higherFirst(float first, float second, float share) {
    static const float soft = 0.08;
    float ahead = (2 * share - 1) * (1 + soft) + second - first;
    return saturate(ahead / soft * 0.5 + 0.5);
}

/// The same for three, of which each is so `near`.
static const float height_counts = 0.35;
static const float soft_edge = 0.05;

float3 higherFirst(float3 near, float3 heights) {
    float3 ahead = near + heights * height_counts;
    float3 shares = max(ahead - max(max(ahead.x, ahead.y), ahead.z) + soft_edge, 0) * float3(near > 0);
    return shares / (shares.x + shares.y + shares.z);
}

/// Without knowing the heights: whether there is any with which it shows.
bool3 canShow(float3 near) {
    return near > max(max(near.x, near.y), near.z) - height_counts - soft_edge;
}

/// The three patches of a plane that are nearest to a place, and how near each one is. Patches are hexagons.
struct Patches {
    int2 which[3];
    float3 near;
};

Patches patchesAt(float2 uv) {
    static const float patches_per_picture = 1.6;

    float2 place = uv * patches_per_picture;
    float2 skewed = float2(place.x - place.y / sqrt(3), place.y * 2 / sqrt(3));
    int2 cell = int2(floor(skewed));
    float2 inside = frac(skewed);
    float rest = 1 - inside.x - inside.y;
    if (rest > 0) return { { cell, cell + int2(0, 1), cell + int2(1, 0) }, float3(rest, inside.y, inside.x) };
    return { { cell + 1, cell + int2(1, 0), cell + int2(0, 1) }, float3(-rest, 1 - inside.y, 1 - inside.x) };
}

/// Three numbers from 0 to 1 that are the same whenever this patch is seen (Jarzynski and Olano 2020, "Hash Functions for GPU
/// Rendering").
float3 randomOf(int2 which) {
    uint3 number = uint3(uint2(which), 7) * 1664525u + 1013904223u;
    number.x += number.y * number.z;
    number.y += number.z * number.x;
    number.z += number.x * number.y;
    number ^= number >> 16u;
    number.x += number.y * number.z;
    number.y += number.z * number.x;
    number.z += number.x * number.y;
    return float3(number >> 8u) / float(1u << 24u);
}

/// Every patch reads another part of the pictures, so that nobody sees them repeat (Mikkelsen 2022, "Practical Real-Time
/// Hex-Tiling"). Where patches meet, whatever is higher shows. With `turns` they are also turned, which only suits the ground: what
/// grows or runs down a wall has to stay upright.
Reading readWithoutRepeating(Scan scan, Laid laid, bool turns) {
    // So far away the pictures are nothing but their average.
    static const float too_far = 0.3;
    if (scan.in_rows != 0 || laid.narrowSize() > too_far) return readScan(scan, laid, laid.read(scan.color));

    Patches patches = patchesAt(laid.uv);
    bool3 can_show = canShow(patches.near);
    Laid parts[3];
    float2 turned[3];
    float4 colors[3];
    float3 heights = 0;
    for (uint i = 0; i < 3; i++) {
        if (!can_show[i]) continue;
        float3 random = randomOf(patches.which[i]);
        turned[i] = turns ? float2(cos(random.z * 6.2832), sin(random.z * 6.2832)) : float2(1, 0);
        parts[i] = laid.turned(turned[i]).moved(random.xy);
        colors[i] = parts[i].read(scan.color);
        heights[i] = colors[i].a;
    }

    float3 shares = higherFirst(select(can_show, patches.near, 0), heights);
    Reading all = nothingRead();
    for (uint i = 0; i < 3; i++) {
        if (shares[i] <= 0) continue;
        Reading one = readScan(scan, parts[i], colors[i]);
        one.slope = turn(one.slope, turned[i]);
        all.add(one, shares[i]);
    }
    return all;
}

/// Over tens of metres nothing real has the same brightness everywhere.
float unevenness(float3 world, float pixel_size) {
    float2 around = world.xz + world.y * float2(0.6, 0.8);
    float wide = softNoise(around / 23, pixel_size / 23);
    float narrow = softNoise(around / 5 + 0.5, pixel_size / 5);
    return 1 + 0.35 * (wide - 0.5) + 0.2 * (narrow - 0.5);
}

/// The three sides from which pictures are thrown onto something, by the axis along which they fly.
struct Side {
    float3 right;
    float3 up;
};
static const Side sides[3] = {
    { float3(0, 0, 1), float3(0, 1, 0) },
    { float3(1, 0, 0), float3(0, 0, -1) },
    { float3(1, 0, 0), float3(0, 1, 0) },
};

static const uint ground_side = 1;

Laid laidOn(Side side, Place place, float2 per_metre) {
    float2 scale = per_metre * float2(1, -1);
    return {
        float2(dot(place.world, side.right), dot(place.world, side.up)) * scale,
        float2(dot(place.to_right, side.right), dot(place.to_right, side.up)) * scale,
        float2(dot(place.to_below, side.right), dot(place.to_below, side.up)) * scale,
    };
}

/// How near each of the three sides is. Those that cannot show are left out.
float3 nearOfSides(float3 normal) {
    float3 near = pow(abs(normal), 4);
    near /= near.x + near.y + near.z;
    return select(canShow(near), near, 0);
}

/// Tilts a normal by how much a surface rises along it (Mikkelsen 2020, "Surface Gradient-Based Bump Mapping
/// Framework").
float3 risen(float3 normal, float3 rise) {
    return normalize(normal - (rise - normal * dot(rise, normal)));
}

Look lookOf(Material material, Place place, Reading reading, float3 rise) {
    float pixel_size = max(length(place.to_right), length(place.to_below));
    // Nothing sends on more light than it gets.
    float3 color = min(reading.color * dyeOf(material) * unevenness(place.world, pixel_size), 0.95);
    // Rough things must not become mirrors where a scan says 0.
    Surface surface = { color, max(reading.rough, 0.08), 0, 0 };
    return { surface, risen(place.normal, rise), reading.shade, reading.height };
}

Look scanAt(Material material, Place place) {
    Scan scan = scanOf(material);
    float3 near = nearOfSides(place.normal);
    // Turning pictures that are not as high as wide would bend them.
    bool is_square = scan.per_metre.x == scan.per_metre.y;
    Reading readings[3];
    float3 heights = 0;
    for (uint i = 0; i < 3; i++) {
        if (near[i] <= 0) continue;
        readings[i] = readWithoutRepeating(scan, laidOn(sides[i], place, scan.per_metre), i == ground_side && is_square);
        heights[i] = readings[i].height;
    }

    float3 shares = higherFirst(near, heights);
    Reading all = nothingRead();
    float3 rise = 0;
    for (uint i = 0; i < 3; i++) {
        if (shares[i] <= 0) continue;
        Reading one = readings[i];
        all.add(one, shares[i]);
        rise += (sides[i].right * one.slope.x + sides[i].up * one.slope.y) * shares[i];
    }
    return lookOf(material, place, all, rise);
}

/// The same for what is made from numbers. It is laid on the side that looks most to it.
Look numbersAt(Material material, Place place) {
    float3 facing = abs(place.normal);
    float2 uv = facing.y >= max(facing.x, facing.z) ? place.world.xz : facing.x > facing.z ? place.world.zy : place.world.xy;
    float pixel_size = max(length(place.to_right), length(place.to_below));
    return numbersAlong(material, place, uv, pixel_size);
}

Look numbersAlong(Material material, Place place, float2 uv, float pixel_size) {
    Surface surface = surfaceOf(material, uv, pixel_size);
    float far = length(frame.eye - place.world);
    float3 normal = normalize(lerp(bumped(place.world, place.normal, surface.height), place.normal, saturate(far / 45)));
    return { surface, normal, 1, 0.5 };
}

/// For ground, rock and walls: laid on from three sides, in its own size. Only while drawing pixels.
Look materialAt(Material material, Place place) {
    return isScan(material.kind) ? scanAt(material, place) : numbersAt(material, place);
}

/// For whatever has its own way to the right and up, such as a trunk or a plank. `uv` counts metres, the second one up.
Look materialAlong(Material material, Place place, float2 uv) {
    float2 to_right = ddx(uv);
    float2 to_below = ddy(uv);
    if (!isScan(material.kind)) return numbersAlong(material, place, uv, max(length(to_right), length(to_below)));

    Scan scan = scanOf(material);
    float2 scale = scan.per_metre * float2(1, -1);
    Laid laid = { uv * scale, to_right * scale, to_below * scale };
    Reading reading = readScan(scan, laid, laid.read(scan.color));

    // Which way in the world is right, and which is up.
    float3 across_below = cross(place.to_below, place.normal);
    float3 across_right = cross(place.normal, place.to_right);
    float area = dot(place.to_right, across_below);
    float3 right = (across_below * to_right.x + across_right * to_below.x) / area;
    float3 up = (across_below * to_right.y + across_right * to_below.y) / area;
    return lookOf(material, place, reading, right * reading.slope.x + up * reading.slope.y);
}

/// By how much to stretch what is wound around a trunk, so that its two ends meet: multiply the first of `uv` with it.
float fittingAround(Material material, float around) {
    if (!isScan(material.kind)) return 1;
    float times = around * scanOf(material).per_metre.x;
    return max(1, round(times)) / times;
}

/// The second one lies over the first, by `share` from 0 to 1. Where they meet, whatever sticks out shows first.
Look over(Look below, Look above, float share) {
    if (share <= 0) return below;
    if (share >= 1) return above;
    float won = higherFirst(below.height, above.height, share);
    Surface surface = {
        lerp(below.surface.color, above.surface.color, won), lerp(below.surface.rough, above.surface.rough, won),
        lerp(below.surface.metal, above.surface.metal, won), 0
    };
    return {
        surface, normalize(lerp(below.normal, above.normal, won)), lerp(below.shade, above.shade, won), lerp(below.height, above.height, won)
    };
}

/// A leaf, a blade or a branch on a sheet.
struct Leaf {
    float3 color;
    float rough;
    /// How much light comes through it.
    float through;
    /// How much of the pixel it covers, from 0 to 1. Give it to `samplesOf`.
    float cover;
    /// How much it rises to the right and up. Give it to `risen`.
    float2 slope;
};

/// The length of a pixel along each side of a sheet, from 0 to 1.
float pixelOn(float2 uv) {
    return max(length(ddx(uv)), length(ddy(uv)));
}

/// Small sizes of a sheet hold how much is covered. The largest one holds an edge as wide as its own pixels, which looks soft from
/// near, so there it becomes as narrow as a pixel of the screen.
float coverOf(uint picture, float stored, float2 uv) {
    float2 size;
    pictures[NonUniformResourceIndex(picture)].GetDimensions(size.x, size.y);
    float texels = pixelOn(uv * size);
    return saturate((stored - 0.5) / min(texels, 1) + 0.5);
}

/// How much of a pixel something on the sheet covers at `uv`, which goes from 0 to 1 over the whole sheet, down as in the picture.
/// For shadows and for whatever only wants to know where the holes are.
float coverAt(Material sheet, float2 uv) {
    uint picture = scanOf(sheet).color;
    return coverOf(picture, pictures[NonUniformResourceIndex(picture)].Sample(tiled, uv).a, uv);
}

Leaf leafAt(Material sheet, float2 uv) {
    Scan scan = scanOf(sheet);
    float4 color = pictures[NonUniformResourceIndex(scan.color)].Sample(tiled, uv);
    float2 rest = pictures[NonUniformResourceIndex(scan.rest)].Sample(tiled, uv).rg;
    float2 slope = slopeOf(pictures[NonUniformResourceIndex(scan.normal)].Sample(tiled, uv).rg);
    return { min(color.rgb * dyeOf(sheet), 0.95), max(rest.r, 0.08), rest.g, coverOf(scan.color, color.a, uv), slope };
}

/// A number from 0 to 1 that stays with its place on a sheet while the eye moves. It changes about as often as pixels do, so it is
/// made from two sizes, one of which fades into the other (Wyman and McGuire 2017, "Hashed Alpha Testing").
float chanceAt(float2 uv) {
    float level = log2(max(pixelOn(uv), 1e-6));
    float finer = randomOf(int2(floor(uv * exp2(-floor(level))))).x;
    float coarser = randomOf(int2(floor(uv * exp2(-floor(level) - 1))) + 4099).x;
    float share = frac(level);
    float mixed = lerp(finer, coarser, share);

    // Mixed numbers are more often in the middle. This makes all of them equally frequent again.
    float less = max(min(share, 1 - share), 1e-3);
    float rest = 1 - less;
    if (mixed < less) return mixed * mixed / (2 * less * rest);
    if (mixed < rest) return (mixed - less / 2) / rest;
    return 1 - (1 - mixed) * (1 - mixed) / (2 * less * rest);
}

/// Which samples of a pixel are covered, for `SV_Coverage`. From far away, where a pixel sees many leaves and holes, it is chance that
/// decides, so that a tree covers as much as from near. With 0 nothing is left to draw: `discard` before asking for any light.
uint samplesOf(float cover, float2 uv) {
    // Any first two, four or eight of these are spread evenly.
    static const float limits[8] = { 0, 0.5, 0.25, 0.75, 0.125, 0.625, 0.375, 0.875 };
    float chance = chanceAt(uv);
    uint samples = 0;
    for (uint i = 0; i < 8; i++) samples |= uint(cover > frac(limits[i] + chance)) << i;
    return samples;
}
