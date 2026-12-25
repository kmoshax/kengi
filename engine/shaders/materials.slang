// What something is made of, seen at one place: a scan of something real, or a surface that is made from numbers. Every piece asks
// here, with a `Material` from its game.
//
// `materialAt` is for whatever has no picture coordinates of its own, such as ground, rocks and walls. `materialAlong` is for
// whatever is wound or laid, such as trunks and planks. `leafAt` is for a sheet of leaves, and `coverAt` for its shadow.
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

    /// How many pictures one pixel sees.
    float pixelSize() {
        return max(length(to_right), length(to_below));
    }
};

/// What the pictures of a scan say. Can be added up.
struct Reading {
    float3 color;
    float height;
    /// How much it rises to the right and up, in metres for each metre.
    float2 slope;
    float rough;
    float shade;
};

Reading mixed(Reading a, Reading b, float share) {
    return {
        lerp(a.color, b.color, share), lerp(a.height, b.height, share), lerp(a.slope, b.slope, share), lerp(a.rough, b.rough, share),
        lerp(a.shade, b.shade, share)
    };
}

float2 slopeOf(float2 stored) {
    float2 way = stored * (255.0 / 127) - 128.0 / 127;
    return -way / sqrt(max(1 - dot(way, way), 0.04));
}

Reading readScan(Scan scan, Laid laid, float4 color) {
    float2 rest = laid.read(scan.rest).rg;
    return { color.rgb, color.a, slopeOf(laid.read(scan.normal).rg), rest.r, rest.g };
}

/// How far one of two that lie at the same place has won, when what is higher shows first. `share` says how much there is of the
/// second one.
float higherFirst(float first, float second, float share) {
    static const float soft = 0.2;
    return saturate((share * (1 + 2 * soft) - soft + (second - first) * share * (1 - share) * 2 - 0.5) / soft + 0.5);
}

/// Smooth patches as large as a few pictures, each with its own number.
float patchAt(float2 uv) {
    static const float patches_in_noise = 64;
    static const float uneven_level = 3;
    return pictures[0].SampleLevel(tiled, uv * 0.45 / patches_in_noise, uneven_level).r * 9;
}

/// Reads another part of the pictures in each patch, so that nobody sees them repeat (after Inigo Quilez, "Texture repetition").
Reading readWithoutRepeating(Scan scan, Laid laid) {
    if (scan.in_rows != 0) return readScan(scan, laid, laid.read(scan.color));

    float place = patchAt(laid.uv);
    float number = floor(place);
    float share = smoothstep(0.25, 0.75, place - number);
    Laid here = laid.moved(sin(float2(3, 7) * number));
    Laid there = laid.moved(sin(float2(3, 7) * (number + 1)));
    if (share <= 0) return readScan(scan, here, here.read(scan.color));
    if (share >= 1) return readScan(scan, there, there.read(scan.color));

    float4 color_here = here.read(scan.color);
    float4 color_there = there.read(scan.color);
    float won = higherFirst(color_here.a, color_there.a, share);
    if (won <= 0) return readScan(scan, here, color_here);
    if (won >= 1) return readScan(scan, there, color_there);
    return mixed(readScan(scan, here, color_here), readScan(scan, there, color_there), won);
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

Laid laidOn(Side side, Place place, float2 per_metre) {
    float2 scale = per_metre * float2(1, -1);
    return {
        float2(dot(place.world, side.right), dot(place.world, side.up)) * scale,
        float2(dot(place.to_right, side.right), dot(place.to_right, side.up)) * scale,
        float2(dot(place.to_below, side.right), dot(place.to_below, side.up)) * scale,
    };
}

/// How much each of the three sides counts. Two of them only meet in a narrow strip.
float3 shareOfSides(float3 normal) {
    float3 shares = pow(abs(normal), 8);
    shares = max(shares / (shares.x + shares.y + shares.z) - 0.02, 0);
    return shares / (shares.x + shares.y + shares.z);
}

/// Tilts a normal by how much a surface rises along it (after Mikkelsen, "Surface Gradient-Based Bump Mapping Framework").
float3 risen(float3 normal, float3 rise) {
    return normalize(normal - (rise - normal * dot(rise, normal)));
}

Look lookOf(Material material, Place place, Reading reading, float3 rise) {
    float pixel_size = max(length(place.to_right), length(place.to_below));
    float3 color = reading.color * material.tint * unevenness(place.world, pixel_size);
    // Rough things must not become mirrors where a scan says 0.
    Surface surface = { color, max(reading.rough, 0.08), 0, 0 };
    return { surface, risen(place.normal, rise), reading.shade, reading.height };
}

Look scanAt(Material material, Place place) {
    Scan scan = scanOf(material);
    float3 shares = shareOfSides(place.normal);
    Reading all = { float3(0), 0, float2(0), 0, 0 };
    float3 rise = 0;
    for (uint i = 0; i < 3; i++) {
        float share = shares[i];
        if (share <= 0) continue;
        Reading one = readWithoutRepeating(scan, laidOn(sides[i], place, scan.per_metre));
        all.color += one.color * share;
        all.height += one.height * share;
        all.rough += one.rough * share;
        all.shade += one.shade * share;
        rise += (sides[i].right * one.slope.x + sides[i].up * one.slope.y) * share;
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
    /// 0 where there is nothing, 1 where there is something, and between them for as much as one pixel.
    float cover;
    /// How much it rises to the right and up. Give it to `risen`.
    float2 slope;
};

float sharpCover(float cover) {
    return saturate((cover - 0.5) / max(fwidth(cover), 1e-3) + 0.5);
}

/// Whether something of the sheet is at `uv`, which goes from 0 to 1 over the whole sheet, down as in the picture. For shadows and for
/// whatever only wants to know where the holes are.
float coverAt(Material sheet, float2 uv) {
    return sharpCover(pictures[NonUniformResourceIndex(scanOf(sheet).color)].Sample(tiled, uv).a);
}

Leaf leafAt(Material sheet, float2 uv) {
    Scan scan = scanOf(sheet);
    float4 color = pictures[NonUniformResourceIndex(scan.color)].Sample(tiled, uv);
    float2 rest = pictures[NonUniformResourceIndex(scan.rest)].Sample(tiled, uv).rg;
    float2 slope = slopeOf(pictures[NonUniformResourceIndex(scan.normal)].Sample(tiled, uv).rg);
    return { color.rgb * sheet.tint, max(rest.r, 0.08), rest.g, sharpCover(color.a), slope };
}
