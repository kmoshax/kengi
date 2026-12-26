// What rain and snow leave behind on everything that has no roof: it gets darker and smoother, water stands in puddles, and snow covers what
// looks up.
__exported import seen;
import noise;
__exported import open_sky;

/// Water that stands on a surface.
struct Puddle {
    /// How much of the surface it covers here, from 0 to 1.
    float share;
    float3 normal;
};

static const float3 snow_color = float3(0.80, 0.83, 0.87);

/// Light that comes back from below a film of water is thrown down again by its surface about half of the time, and meets the ground once
/// more (Lekner and Dorf, "Why some things are darker when wet", 1988). Each colour loses more the darker it is, so colours get stronger.
float3 underFilm(float3 color, float soaked) {
    static const float thrown_back = 0.55;
    return lerp(color, color * (1 - thrown_back) / (1 - thrown_back * color), soaked);
}

/// How much water a surface draws in. What is smooth has no room for it.
float porosity(float rough) {
    return saturate((rough - 0.35) / 0.45);
}

/// How much more or less of everything lies here than elsewhere, from 0 to 1, in patches of a few metres with torn edges.
float unevenly(float3 position, float pixel_size) {
    float patches = softNoise(position.xz * 0.23 + position.y * 0.11, pixel_size * 0.23);
    float torn = softNoise(position.xz * 1.9 + 17, pixel_size * 1.9);
    return patches * 0.72 + torn * 0.28;
}

/// How much rain a surface has got that is turned like this. A wall gets what the wind carries against it, and what runs down.
float caught(float3 position, float3 normal, float pixel_size) {
    static const float runs_down = 0.3;
    float beside = max(abs(normal.x), abs(normal.z)) > 0.5 ? dot(position.xz, float2(normal.z, -normal.x)) : 0;
    float streaks = smoothstep(0.45, 0.7, softNoise(float2(beside * 1.7, position.y * 0.06), pixel_size * 1.7));
    return saturate(dot(normal, frame.weather.toward_sky) * 2.5 + runs_down * streaks);
}

/// Rings of drops that fall into water, as the slope that they give it. In each cell of a grid one drop after another falls, each time
/// somewhere else, and its ring gets wider until it is gone (Sébastien Lagarde, "Water drop 2b", 2013).
float2 ringsIn(float2 place, float cell_size, float salt) {
    static const float lasts = 0.7;
    float2 cell = floor(place / cell_size);
    float turn = frame.time / lasts + hash(float3(cell, salt));
    float3 drop = float3(cell, floor(turn) + salt * 7);
    float age = frac(turn);
    if (hash(drop + 3) > frame.weather.rain * 1.6 + 0.1) return 0;

    float2 middle = (cell + 0.3 + 0.4 * float2(hash(drop), hash(drop + 11))) * cell_size;
    float2 way = place - middle;
    float far = length(way);
    // Two waves follow each other, and the first of them has come this far.
    static const float wave = 0.045;
    float behind = age * cell_size * 0.32 - far;
    if (behind < 0 || behind > 2 * wave) return 0;
    return way / max(far, 1e-3) * sin(behind / wave * 6.283) * (1 - age) * (1 - age);
}

/// The slope of water in the rain.
float2 rainOnWater(float2 place, float pixel_size) {
    static const float smallest_seen = 0.03;
    float seen = saturate(1.5 - pixel_size / smallest_seen);
    if (frame.weather.rain <= 0 || seen <= 0) return 0;

    float2 slope = ringsIn(place, 0.31, 1) + ringsIn(place + 0.47, 0.23, 2) + ringsIn(place * 1.0001 + 0.19, 0.17, 3);
    return slope * 0.22 * seen;
}

/// Water gathers in hollows, and runs off where the ground is steep. No ground is as flat as a map has it, so some hollows are only here.
Puddle puddleAt(float3 position, float3 normal, float wet, float pixel_size) {
    // From here on water gathers, and rises so many metres.
    static const float gathers = 0.4;
    static const float highest = 0.044;
    static const float own_hollows = 0.1;
    static const float runs_off = 0.9;

    Puddle puddle = { 0, float3(0, 1, 0) };
    float level = saturate((wet - gathers) / (1 - gathers)) * highest;
    if (level <= 0 || normal.y < 0.8) return puddle;

    Lie lie = lieOf(position);
    float ground = unevenly(position, pixel_size) * own_hollows - lie.hollow + max(lie.steepness - 0.03, 0) * runs_off;
    // Small stones stand out of shallow water.
    puddle.share = smoothstep(0, 0.012, level - ground - (1 - normal.y) * 0.05);
    float2 slope = rainOnWater(position.xz, pixel_size);
    puddle.normal = normalize(float3(-slope.x, 1, -slope.y));
    return puddle;
}

/// How much snow lies on a surface, from 0 to 1. The steeper it is, the sooner it falls off.
float covered(float3 position, float3 normal, float lying, float pixel_size) {
    if (lying <= 0) return 0;
    float crumbs = softNoise(position.xz * 14, pixel_size * 14);
    return smoothstep(0, 0.3, lying * 1.6 - unevenly(position, pixel_size) * 0.7 - crumbs * 0.25 - (1 - normal.y) * 1.3);
}

/// Soft heaps, with small grains.
float3 snowNormal(float3 position, float3 normal, float pixel_size) {
    static const float step = 0.06;
    float2 place = position.xz * 1.3;
    float here = softNoise(place, pixel_size * 1.3);
    float2 rises = float2(softNoise(place + float2(step, 0), pixel_size), softNoise(place + float2(0, step), pixel_size)) - here;
    float3 heaped = normalize(float3(-rises.x, step * 5, -rises.y));
    return normalize(lerp(normal, heaped, 0.8 * saturate(normal.y)));
}

/// Rain that has just fallen lies as a thin skin on what is flat, and evens out the small things below it. Soil draws it in at once.
Puddle skinOn(Seen seen, float wet) {
    float stays = lerp(0.75, 0.45, porosity(seen.rough)) * smoothstep(0.75, 0.95, seen.normal.y);
    return { seen.rough == 1 ? 0 : wet * wet * stays, normalize(lerp(seen.normal, float3(0, 1, 0), 0.6)) };
}

/// Changes what was told about a surface into what it is in this weather. `pixel_size` is how many metres a pixel shows there. On what
/// `is_carried` nothing stays but a film of water.
Puddle weathered(inout Seen seen, float3 position, float pixel_size, bool is_carried) {
    Puddle puddle = { 0, float3(0, 1, 0) };
    float open = openToSky(position, seen.normal);
    if (open <= 0) return puddle;

    bool grows = seen.nature == thin || seen.nature == crown;
    float metal = seen.nature == plain ? seen.share : 0;
    float wet = frame.weather.wet * open * (grows ? 1 : caught(position, seen.normal, pixel_size));
    if (wet > 0) {
        if (!grows && !is_carried) {
            Puddle skin = skinOn(seen, wet);
            puddle = puddleAt(position, seen.normal, frame.weather.wet * open, pixel_size);
            puddle = { lerp(skin.share, 1, puddle.share), normalize(lerp(skin.normal, puddle.normal, puddle.share)) };
        }
        float draws_in = porosity(seen.rough);
        seen.color = underFilm(seen.color, wet * (1 - metal) * lerp(0.25, 1, draws_in));
        seen.rough = lerp(seen.rough, max(seen.rough * 0.42, 0.12), wet);
    }

    float white = is_carried ? 0 : covered(position, seen.normal, frame.weather.white * open, pixel_size);
    if (white > 0) {
        seen.color = lerp(seen.color, snow_color, white);
        seen.rough = lerp(seen.rough, 0.85, white);
        if (!grows) {
            seen.normal = normalize(lerp(seen.normal, snowNormal(position, seen.normal, pixel_size), white));
            seen.share = metal * (1 - white);
        }
        puddle.share *= 1 - white;
    }
    return puddle;
}

/// The same in short, for what a ray has found.
float3 weatheredColor(float3 color, float3 normal, float3 position) {
    if (frame.weather.wet + frame.weather.white <= 0 || !isUnderOpenSky(position + normal * 0.3)) return color;

    static const float rough_size = 1;
    color = underFilm(color, frame.weather.wet * saturate(normal.y + 0.3));
    return lerp(color, snow_color, covered(position, normal, frame.weather.white, rough_size));
}
