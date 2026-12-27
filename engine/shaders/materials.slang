// What something is made of, seen at one place: a scan of something real, a picture that is painted over scans, or a surface that is
// made from numbers. Every piece asks here, with a `Material` from its game.
//
// `materialAt` is for whatever has no picture coordinates of its own, such as ground, rocks and walls. `materialAlong` is for
// whatever is wound or laid, such as trunks and planks, and `materialOn` for walls whose corners say how pictures lie on them.
// `leafAt` is for a sheet of leaves. What has holes needs `coverAt` and `isCovered`.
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
    /// How much of it is a clean pane. See `litBehindGlass` in glass.slang.
    float glass = 0;
    /// What comes from a lamp behind it.
    float3 shining = 0;
    /// How much of the sun comes past what grows on it.
    float sun = 1;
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

    Laid scaled(float2 by) {
        return { uv * by, to_right * by, to_below * by };
    }

    /// By a cosine and a sine.
    Laid turned(float2 by) {
        return { turn(uv, by), turn(to_right, by), turn(to_below, by) };
    }

    /// The same place, seen through a pixel that is at least so many pictures wide.
    Laid blurred(float2 wide) {
        return { uv, max(abs(to_right), float2(wide.x, 0)), max(abs(to_below), float2(0, wide.y)) };
    }

    /// How many pictures one pixel sees, where it is narrow.
    float narrowSize() {
        return min(length(to_right), length(to_below));
    }
};

/// Where a pixel sees so much of a picture, all of its bumps together are flat.
static const float flat_from = 0.04;

/// What the pictures of a scan say.
struct Reading {
    float3 color;
    float height;
    /// How much it rises to the right and up, in metres for each metre.
    float2 slope;
    float rough;
    float shade;
    float metal;

    [mutating] void add(Reading other, float by) {
        color += other.color * by;
        height += other.height * by;
        slope += other.slope * by;
        rough += other.rough * by;
        shade += other.shade * by;
        metal += other.metal * by;
    }

    Reading dividedBy(float sum) {
        return { color / sum, height / sum, slope / sum, rough / sum, shade / sum, metal / sum };
    }
};

Reading nothingRead() {
    return { float3(0), 0, float2(0), 0, 0, 0 };
}

float2 slopeOf(float2 stored) {
    float2 way = stored * (255.0 / 127) - 128.0 / 127;
    return -way / sqrt(max(1 - dot(way, way), 0.04));
}

Reading readScan(Scan scan, Laid laid, float4 color) {
    float2 rest = laid.read(scan.rest).rg;
    float bumps = saturate(2 - laid.narrowSize() / flat_from);
    float2 slope = bumps > 0 ? slopeOf(laid.read(scan.normal).rg) * bumps : float2(0);
    bool has_metal = scan.fourth == metals;
    return { color.rgb, has_metal ? 0.5 : color.a, slope, rest.r, rest.g, has_metal ? color.a : 0 };
}

/// How far the second of two that lie at the same place has won, for a `share` from 0 to 1. What sticks out shows first, so the edge
/// runs around stones and twigs and not through them.
float higherFirst(float first, float second, float share) {
    static const float soft = 0.08;
    float ahead = (2 * share - 1) * (1 + soft) + second - first;
    return saturate(ahead / soft * 0.5 + 0.5);
}

/// The same for any number of them, one after the other: how much one counts that is so far `behind` the nearest one. Nothing has to
/// be kept until all heights are known, because arrays would go to slow memory. In the end, divide by the sum of all.
float countOf(float behind, float height, float height_counts) {
    static const float sharpness = 60;
    return exp((height * height_counts - behind) * sharpness);
}

/// Without knowing the heights: whether there is any with which it shows.
bool canShow(float behind, float height_counts) {
    return behind < height_counts + 0.06;
}

float largestOf(float3 numbers) {
    return max(max(numbers.x, numbers.y), numbers.z);
}

/// A pixel that sees many stones sees no single height. So the further away, the fewer pictures have to be read to know what shows.
float heightCounts(float narrow_size) {
    return 0.35 * saturate(1 - narrow_size / flat_from);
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

/// Of three that meet at a place, the one that a weak card reads: mostly the nearest. Close to where they meet chance decides, another way
/// in each picture, and many pictures together look as if they were mixed.
uint oneOf(float3 near, float2 place) {
    static const float wide = 0.12;
    static const float finest = 4096;

    float3 chance = frac(randomOf(int2(floor(place * finest))) + frame.turn);
    float3 pulled = near + chance * wide;
    if (pulled.x >= max(pulled.y, pulled.z)) return 0;
    return pulled.y >= pulled.z ? 1 : 2;
}

/// A patch that is seen from its own middle, turned and moved by chance.
struct PatchLaid {
    Laid laid;
    float2 turned;
};

PatchLaid patchOf(int2 which, Laid laid, bool turns) {
    float3 random = randomOf(which);
    float2 turned = turns ? float2(cos(random.z * 6.2832), sin(random.z * 6.2832)) : float2(1, 0);
    return { laid.turned(turned).moved(random.xy), turned };
}

Reading readPatch(Scan scan, PatchLaid patch, float4 color) {
    Reading reading = readScan(scan, patch.laid, color);
    reading.slope = turn(reading.slope, patch.turned);
    return reading;
}

/// Every patch reads another part of the pictures, so that nobody sees them repeat (Mikkelsen 2022, "Practical Real-Time
/// Hex-Tiling"). Where patches meet, whatever is higher shows. With `turns` they are also turned, which only suits the ground: what
/// grows or runs down a wall has to stay upright.
Reading readWithoutRepeating(Scan scan, Laid laid, bool turns) {
    // So far away the pictures are nothing but their average.
    static const float too_far = 0.3;
    static const float too_little = 0.02;
    if (scan.order == rows || laid.narrowSize() > too_far) return readScan(scan, laid, laid.read(scan.color));

    Patches patches = patchesAt(laid.uv);
    if (!is_strong) {
        PatchLaid patch = patchOf(patches.which[oneOf(patches.near, laid.uv)], laid, turns);
        return readPatch(scan, patch, patch.laid.read(scan.color));
    }

    float nearest = largestOf(patches.near);
    float height_counts = heightCounts(laid.narrowSize());
    Reading all = nothingRead();
    float sum = 0;
    for (uint i = 0; i < 3; i++) {
        float behind = nearest - patches.near[i];
        if (!canShow(behind, height_counts)) continue;
        PatchLaid patch = patchOf(patches.which[i], laid, turns);
        float4 color = patch.laid.read(scan.color);

        float count = countOf(behind, color.a, height_counts);
        if (count < sum * too_little) continue;
        all.add(readPatch(scan, patch, color), count);
        sum += count;
    }
    return all.dividedBy(sum);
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

float3 nearOfSides(float3 normal) {
    float3 near = pow(abs(normal), 4);
    return near / (near.x + near.y + near.z);
}

uint nearestSide(float3 normal) {
    float3 facing = abs(normal);
    return facing.y >= max(facing.x, facing.z) ? ground_side : facing.x > facing.z ? 0 : 2;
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
    Surface surface = { color, max(reading.rough, 0.08), reading.metal, 0 };
    return { surface, risen(place.normal, rise), reading.shade, reading.height };
}

Look scanAt(Material material, Place place) {
    Scan scan = scanOf(material);
    float pixel_size = min(length(place.to_right), length(place.to_below));
    float height_counts = heightCounts(pixel_size * scan.per_metre.x);
    float3 near = nearOfSides(place.normal);
    float nearest = largestOf(near);
    // Turning pictures that are not as high as wide would bend them.
    bool may_turn = scan.order == no_order && scan.per_metre.x == scan.per_metre.y;

    Reading all = nothingRead();
    float3 rise = 0;
    float sum = 0;
    uint only = is_strong ? 0 : oneOf(near, place.world.xz + place.world.y);
    for (uint i = 0; i < 3; i++) {
        float behind = nearest - near[i];
        if (is_strong ? !canShow(behind, height_counts) : i != only) continue;
        Reading one = readWithoutRepeating(scan, laidOn(sides[i], place, scan.per_metre), i == ground_side && may_turn);
        float count = is_strong ? countOf(behind, one.height, height_counts) : 1;
        all.add(one, count);
        rise += (sides[i].right * one.slope.x + sides[i].up * one.slope.y) * count;
        sum += count;
    }
    return lookOf(material, place, all.dividedBy(sum), rise / sum);
}

/// The same for what is made from numbers. It is laid on the side that looks most to it.
Look numbersAt(Material material, Place place) {
    uint side = nearestSide(place.normal);
    float2 uv = side == ground_side ? place.world.xz : side == 0 ? place.world.zy : place.world.xy;
    float pixel_size = max(length(place.to_right), length(place.to_below));
    return numbersAlong(material, place, uv, pixel_size);
}

Look numbersAlong(Material material, Place place, float2 uv, float pixel_size) {
    Surface surface = surfaceOf(material, uv, pixel_size);
    float far = length(frame.eye - place.world);
    float3 normal = normalize(lerp(bumped(place.world, place.normal, surface.height), place.normal, saturate(far / 45)));
    return { surface, normal, 1, 0.5, 0, material.kind == lamp ? material.tint : float3(0) };
}

/// Which way in the world a picture goes on to its right and up. Their lengths say how much of it fits into a metre.
struct Ways {
    float3 right;
    float3 up;

    float3 rise(float2 slope) {
        return right * slope.x + up * slope.y;
    }
};

Ways waysOf(Place place, Laid laid) {
    float3 across_below = cross(place.to_below, place.normal);
    float3 across_right = cross(place.normal, place.to_right);
    float area = dot(place.to_right, across_below);
    if (area == 0) return { float3(0), float3(0) };
    return {
        (across_below * laid.to_right.x + across_right * laid.to_below.x) / area,
        (across_below * laid.to_right.y + across_right * laid.to_below.y) / area,
    };
}

/// `metres` go to the right and up.
Look scanAlong(Material material, Place place, Laid metres) {
    Scan scan = scanOf(material);
    Laid laid = metres.scaled(scan.per_metre * float2(1, -1));
    Reading reading = scan.order == grain ? readWithoutRepeating(scan, laid, false) : readScan(scan, laid, laid.read(scan.color));
    return lookOf(material, place, reading, waysOf(place, metres).rise(reading.slope));
}

/// What has rows or a grain lies as the corners say. All else is laid on in a way that never repeats.
Look scanOn(Material material, Place place, Laid metres) {
    return scanOf(material).order == no_order ? scanAt(material, place) : scanAlong(material, place, metres);
}

/// Old glass was drawn upwards, so it has long waves, and what it mirrors is bent by them. How much it rises to the right and up at a
/// place in metres.
float2 slopeOfGlass(float2 metres, float pixel_size) {
    static const float2 waves = float2(3.5, 1.4);
    static const float deep = 0.03;
    static const float step = 0.03;
    float here = softNoise(metres * waves, pixel_size * waves.x);
    float right = softNoise((metres + float2(step, 0)) * waves, pixel_size * waves.x);
    float up = softNoise((metres + float2(0, step)) * waves, pixel_size * waves.x);
    return (float2(right, up) - here) / step * deep;
}

/// From 0 to 1. It has run down with the rain, and `at_frame`, from 0 to 1, more of it stays.
float dustOnGlass(float2 metres, float pixel_size, float at_frame) {
    float spots = softNoise(metres * 4, pixel_size * 4);
    float runs = softNoise(metres * float2(18, 1.6), pixel_size * 18);
    return saturate(1.1 * spots * runs + at_frame * (0.35 + 0.6 * spots));
}

/// `behind` is the colour of what is behind the glass, and `shining` its own light. Dust stays where nobody wipes, `at_frame`.
Look behindGlass(Place place, Laid metres, float3 behind, float3 shining, float at_frame) {
    static const float3 dust_color = float3(0.24, 0.22, 0.18);

    float pixel_size = max(length(place.to_right), length(place.to_below));
    float dust = dustOnGlass(metres.uv, pixel_size, at_frame);
    Surface surface = { lerp(behind * 0.6, dust_color, 0.6 * dust), 0.9, 0, 0 };
    float3 normal = risen(place.normal, waysOf(place, metres).rise(slopeOfGlass(metres.uv, pixel_size)));
    return { surface, normal, 1, 0, 1 - 0.85 * dust, shining };
}

/// What the picture shows there is behind the glass.
Look paneOn(Scan picture, Place place, Laid laid, Laid metres, float3 color) {
    static const float dusty_edge = 0.16;
    float around = laid.blurred(dusty_edge * picture.per_metre).read(picture.color).a;
    return behindGlass(place, metres, color, color * picture.shining, 1 - smoothstep(0.3, 0.95, around));
}

/// As bright as it is, but not in the colours of its scan.
Look coloredAs(float3 color, Look look) {
    static const float3 seen = float3(0.21, 0.72, 0.07);
    look.surface.color = min(color * dot(look.surface.color, seen) / max(dot(color, seen), 1e-4), 0.95);
    return look;
}

/// The picture says which colour is where, and the scans under it what everything looks like from near: their colours only vary it.
/// `laid` goes down as the picture does.
Look paintedOn(Material material, Place place, Laid laid) {
    Scan picture = scanOf(material);
    Laid metres = laid.scaled(float2(1, -1) / picture.per_metre);
    float4 shown = laid.read(picture.color);
    float3 color = shown.rgb * dyeOf(material);

    // Packing leaves a little of the second one everywhere, and it would cost as much as if it were seen.
    float share = picture.second == no_scan ? 0 : saturate((shown.a - 0.05) / 0.9);
    Look first = {};
    Look second = {};
    if (share < 1) first = coloredAs(color, scanOn({ color, first_scan + picture.over }, place, metres));
    if (share > 0) second = picture.second == old_glass ? paneOn(picture, place, laid, metres, color)
        : coloredAs(color, scanOn({ color, first_scan + picture.second }, place, metres));
    Look look = share <= 0 ? first : share >= 1 ? second : over(first, second, share);

    if (picture.normal != no_picture) {
        look.normal = risen(look.normal, waysOf(place, metres).rise(slopeOf(laid.read(picture.normal).rg)));
    }
    return look;
}

/// For ground, rock and walls: laid on from three sides, in its own size. Only while drawing pixels.
Look materialAt(Material material, Place place) {
    if (!isScan(material.kind)) return numbersAt(material, place);
    Scan scan = scanOf(material);
    // Seen from three sides at once, nobody would know what a picture shows.
    if (isPainted(scan)) return paintedOn(material, place, laidOn(sides[nearestSide(place.normal)], place, scan.per_metre));
    return scanAt(material, place);
}

/// For whatever has its own way to the right and up, such as a trunk or a plank. `uv` counts metres, the second one up.
Look materialAlong(Material material, Place place, float2 uv) {
    Laid metres = { uv, ddx(uv), ddy(uv) };
    if (!isScan(material.kind)) return numbersAlong(material, place, uv, max(length(metres.to_right), length(metres.to_below)));
    Scan scan = scanOf(material);
    if (isPainted(scan)) return paintedOn(material, place, metres.scaled(scan.per_metre * float2(1, -1)));
    return scanAlong(material, place, metres);
}

/// For walls whose corners say how pictures lie on them. Of a painted picture `uv` counts pictures, of all else metres, and the second
/// one goes down.
Look materialOn(Material material, Place place, float2 uv) {
    Laid laid = { uv, ddx(uv), ddy(uv) };
    if (material.kind == pane) return behindGlass(place, laid.scaled(float2(1, -1)), material.tint, 0, 0.25);
    if (!isScan(material.kind)) return numbersAlong(material, place, uv, max(length(laid.to_right), length(laid.to_below)));
    if (isPainted(scanOf(material))) return paintedOn(material, place, laid);
    return scanOn(material, place, laid.scaled(float2(1, -1)));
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
        surface, normalize(lerp(below.normal, above.normal, won)), lerp(below.shade, above.shade, won), lerp(below.height, above.height, won),
        lerp(below.glass, above.glass, won), lerp(below.shining, above.shining, won), lerp(below.sun, above.sun, won)
    };
}

/// A leaf, a blade or a branch on a sheet.
struct Leaf {
    float3 color;
    float rough;
    /// How much light comes through it.
    float through;
    /// How much of the pixel it covers, from 0 to 1. Give it to `isCovered`.
    float cover;
    /// How much it rises to the right and up. Give it to `risen`.
    float2 slope;
};

/// The length of a pixel along each side of a sheet, from 0 to 1.
float pixelOn(float2 uv) {
    return max(length(ddx(uv)), length(ddy(uv)));
}

/// Small sizes of a sheet hold how much is covered. The largest one holds an edge as wide as its own pixels, which looks soft from
/// near, so there it becomes as narrow as a pixel of the screen. Packing leaves full and empty places a little less so, which would
/// become single dots.
float coverOf(uint picture, float stored, float2 uv) {
    float2 size;
    pictures[NonUniformResourceIndex(picture)].GetDimensions(size.x, size.y);
    float texels = pixelOn(uv * size);
    return saturate((stored - 0.5) / min(texels, 0.92) + 0.5);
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

/// Whether a pixel is drawn that is covered so much. An edge that can be seen is drawn as it is. From far away, where a pixel sees many
/// leaves and holes, it is chance that decides, so that a tree covers as much as from near. `turn` moves the chances: with
/// `frame.turn` all pictures together know how much is covered, and with 0 a shadow stays as it is. Only while drawing pixels.
bool isCovered(float cover, float2 uv, float turn) {
    // Across an edge the cover changes as fast as it can. Where it is in between and stays so, there are many edges.
    float is_edge = saturate(fwidth(cover) / max(2 * cover * (1 - cover), 1e-3));
    return cover > lerp(frac(chanceAt(uv) + turn), 0.5, is_edge);
}
