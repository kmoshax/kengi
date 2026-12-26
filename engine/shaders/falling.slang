// Rain and snow while they fall. Nobody remembers a single drop: where each of them is follows from its number and from the time. All of them
// together fill boxes that go along with the eye, and whoever leaves a box on one side comes back on the other.
import light;
import noise;
import open_sky;

/// For how long an eye sees something at once. What is quick becomes a streak.
static const float seen_at_once = 0.018;

struct FallingPoint {
    float4 place : SV_Position;
    /// Across it from -1 to 1, and along it in the same measure. It ends at `length`.
    float2 inside : INSIDE;
    nointerpolation float3 light : LIGHT;
    nointerpolation float length : LENGTH;
    nointerpolation float hides : HIDES;
};

static const float2 corners[6] = {
    float2(-1, 0), float2(1, 0), float2(1, 1),
    float2(-1, 0), float2(1, 1), float2(-1, 1),
};

static const FallingPoint nowhere = { float4(0), float2(0), float3(0), 0, 0 };

float3 chancesOf(uint which) {
    return float3(hash(float3(which & 1023, which >> 10, 1)), hash(float3(which & 1023, which >> 10, 2)), hash(float3(which & 1023, which >> 10, 3)));
}

/// A box around the eye, of which more lies ahead.
struct Around {
    float side;
    float3 middle;

    __init(uint layer) {
        side = finest_fall * pow(float(fall_growth), layer);
        middle = frame.eye + frame.forward * side * 0.3;
    }

    /// The one of all places that are a whole number of boxes apart that is in this one.
    float3 bring(float3 place) {
        float3 past = place - middle + side * 0.5;
        return place - floor(past / side) * side;
    }

    /// 0 at the sides, so that nobody sees anything come or go.
    float nearness(float3 place) {
        float3 away = abs(place - middle) / (side * 0.5);
        return saturate((1 - max(away.x, max(away.y, away.z))) * 5);
    }
};

/// The light that something clear and round gathers from everywhere. A lamp behind it shines through.
float3 lightThrough(float3 position, float3 to_eye, bool is_near) {
    static const float through = 0.5;
    float3 light = lightOfProbe(*frame.open, float3(0, 1, 0)) * 0.7 + lightOfProbe(*frame.open, -to_eye) * 0.3;
    light += frame.sun_light * (0.12 + 0.5 * pow(saturate(dot(-to_eye, frame.sun_direction)), 6));
    if (is_near) light += through * (lamplight(position, -to_eye) + 0.4 * lamplight(position, to_eye));
    return light;
}

/// A streak from one place to another. Nothing gets thinner than a pixel: it hides less instead.
FallingPoint streak(uint vertex, float3 begins, float3 ends, float width, float hides, float3 light) {
    float2 corner = corners[vertex];
    float3 way = ends - begins;
    float far = length(way);
    way /= max(far, 1e-5);

    float3 at = corner.y == 0 ? begins : ends;
    float away = dot(at - frame.eye, frame.forward);
    float pixel = max(away, 0.05) * frame.tan_y * 2 / frame.drawn.y;
    float seems = max(width, pixel * 1.1);
    float radius = seems * 0.5;
    float3 aside = cross(way, normalize(at - frame.eye));
    aside = length(aside) > 1e-3 ? normalize(aside) : frame.right;

    FallingPoint output;
    output.place = mul(frame.view, float4(at + aside * (corner.x * radius) + way * ((corner.y * 2 - 1) * radius), 1));
    output.length = far / radius;
    output.inside = float2(corner.x, corner.y == 0 ? -1 : output.length + 1);
    output.light = light;
    output.hides = hides * min(width / seems, 1);
    return output;
}

/// Larger drops for the boxes farther away, where each of them stands for many.
[shader("vertex")]
FallingPoint rainVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    static const float width = 0.0022;
    static const float shows = 0.34;

    uint layer = which % fall_layers;
    Around around = Around(layer);
    float3 chance = chancesOf(which);
    float3 at = around.bring(chance * around.side + frame.weather.rain_fallen);

    // Rain comes in sheets that the wind drives along.
    float2 driven = at.xz - frame.weather.rain_fallen.xz;
    float sheets = lerp(0.35, 1.25, softNoise(driven * 0.09 + at.y * 0.05, 0.05));
    float away = length(at - frame.eye);
    float hides = shows * sheets * around.nearness(at) * saturate(away * 1.6 - 0.6) * throughAir((at - frame.eye) / away, away).g;
    if (hides < 0.004 || !isUnderOpenSky(at)) return nowhere;

    float3 to_eye = (frame.eye - at) / away;
    return streak(vertex, at, at + frame.weather.rain_way * seen_at_once, width * pow(2.2, layer), hides, lightThrough(at, to_eye, layer < 2));
}

[shader("vertex")]
FallingPoint snowVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    static const float width = 0.006;

    uint layer = which % fall_layers;
    Around around = Around(layer);
    float3 chance = chancesOf(which);
    // Some fall faster, in steps with which all of them come back at the same time.
    float quickness = (6 + float(which / fall_layers % 5)) / 8;
    float3 at = around.bring(chance * around.side + frame.weather.snow_fallen * quickness);

    // They sway on their way down.
    float2 sway = float2(chance.x, chance.z) * 40 + frame.time * (1.1 + 1.3 * chance.yx);
    at.xz += 0.09 * float2(sin(sway.x), cos(sway.y));
    float3 way = frame.weather.snow_way * quickness + float3(cos(sway.x), 0, -sin(sway.y)) * 0.15;

    float away = length(at - frame.eye);
    float hides = around.nearness(at) * saturate(away * 1.5 - 0.6) * throughAir((at - frame.eye) / away, away).g;
    if (hides < 0.004 || !isUnderOpenSky(at)) return nowhere;

    float own_width = width * (0.6 + 0.9 * chance.y) * pow(1.7, layer);
    float3 to_eye = (frame.eye - at) / away;
    return streak(vertex, at, at + way * seen_at_once, own_width, hides * 0.85, lightThrough(at, to_eye, layer < 2));
}

/// Round at both ends, and softer at its sides than in the middle.
[shader("fragment")]
float4 fallingPixel(FallingPoint input) : SV_Target {
    float past_the_end = max(max(-input.inside.y, input.inside.y - input.length), 0);
    float from_middle = length(float2(input.inside.x, past_the_end));
    float hides = input.hides * saturate((1 - from_middle * from_middle) * 1.4);
    return float4(input.light * hides, hides);
}

struct SplashPoint {
    float4 place : SV_Position;
    /// Sideways from -1 to 1, and up from 0 to 1.
    float2 inside : INSIDE;
    nointerpolation float3 light : LIGHT;
    nointerpolation float hides : HIDES;
    nointerpolation float age : AGE;
    nointerpolation float chance : CHANCE;
};

/// Where a drop hits something it throws up smaller ones, and there they stay, wherever the eye turns. They come wherever the maps of the
/// roofs say that rain lands.
[shader("vertex")]
SplashPoint splashVertex(uint vertex : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) {
    static const float lasts = 0.22;
    static const float reach = 18;
    static const uint splash_layers = 2;
    static const SplashPoint none_here = { float4(0), float2(0), float3(0), 0, 0, 0 };

    float turn = frame.time / lasts + hash(float3(which & 1023, which >> 10, 5));
    float salt = floor(turn) % 4096;
    float3 chance = float3(hash(float3(which, salt, 1)), hash(float3(which, salt, 2)), hash(float3(which, salt, 3)));

    // As many in each box, so there are more of them near the eye, where they can be seen.
    Around around = Around(which % splash_layers);
    float3 through = around.bring(chance * around.side);
    through.y = frame.eye.y;
    float hides = 0.35 * around.nearness(through);
    Optional<float3> lands = whereItLands(through);
    if (hides <= 0 || !lands.hasValue) return none_here;

    float3 at = lands.value;
    float3 to_eye = frame.eye - at;
    float away = length(to_eye);
    to_eye /= away;
    if (away < 0.7 || away > reach) return none_here;

    float size = 0.010 + 0.016 * chance.z * chance.z;
    float2 corner = corners[vertex];
    float3 aside = normalize(cross(float3(0, 1, 0), to_eye) + float3(1e-4, 0, 0));
    SplashPoint output;
    float3 world = at + aside * (corner.x * size) + float3(0, 1, 0) * (corner.y * size * 1.3 + 0.002) + to_eye * 0.01;
    output.place = mul(frame.view, float4(world, 1));
    output.inside = corner;
    output.light = lightThrough(at, to_eye, true);
    output.hides = hides * saturate(1.6 - 2 * away / reach);
    output.age = frac(turn);
    output.chance = chance.z;
    return output;
}

/// Small drops, each on its own way up and down again.
[shader("fragment")]
float4 splashPixel(SplashPoint input) : SV_Target {
    static const int drop_count = 6;

    float hides = 0;
    for (int i = 0; i < drop_count; i++) {
        float own = hash(float3(i, input.chance * 91, 7));
        float2 thrown = float2((i + 0.5) / drop_count * 2 - 1, 0.45 + 0.55 * own);
        float2 at = float2(thrown.x * input.age, thrown.y * 4 * input.age * (1 - input.age));
        float2 way = (input.inside - at) / float2(1, 1.3);
        hides += exp(-dot(way, way) * 180);
    }
    // At first a small sheet of water stands up around the place.
    float2 sheet = input.inside / float2(0.25 + input.age, 0.35);
    hides += 0.5 * saturate(1 - input.age * 3) * saturate(1 - dot(sheet, sheet));
    hides = saturate(hides) * input.hides * (1 - input.age * input.age);
    return float4(input.light * hides, hides);
}
