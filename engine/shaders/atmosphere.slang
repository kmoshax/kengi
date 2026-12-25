// Measures the clear sky from what the air is made of (Hillaire 2020, A Scalable and Production Ready Sky and Atmosphere Rendering
// Technique). In all of it the sun stands above x, because only the height of the sun matters and how far beside it one looks.
import air;

static const float pi = 3.14159265;
/// How high there is any air.
static const float air_ends = 80e3;
/// The share of light that ground sends back which nobody described.
static const float far_ground = 0.2;

/// What the air does to light on each metre.
struct Stuff {
    float3 gas_sends;
    float3 haze_sends;
    float3 takes;

    float3 sends() { return gas_sends + haze_sends; }
};

Stuff stuffAt(float height) {
    Air air = frame.air;
    float gas = exp(-height * air.gas_falls);
    float haze = exp(-height * air.haze_falls);
    float ozone = max(0, 1 - abs(height - air.ozone_height) / air.ozone_reach);
    return { air.gas * gas, air.haze_sends * haze, air.gas * gas + air.haze_takes * haze + air.ozone * ozone };
}

/// A way through the air, straight on from a height. `up` is 1 toward the zenith and 0 along the ground.
struct Way {
    float height;
    float up;

    float radius() { return frame.air.earth + height; }

    float heightAfter(float far) {
        float longer = far * (far + 2 * radius() * up);
        return height + longer / (sqrt(radius() * radius() + longer) + radius());
    }

    /// How far it is to the ground, or -1 when the way goes past it.
    float toGround() {
        float down = radius() * up;
        float inside = down * down - height * (height + 2 * frame.air.earth);
        return up < 0 && inside > 0 ? -down - sqrt(inside) : -1;
    }

    float toSpace() {
        float along = radius() * up;
        return sqrt(along * along + (air_ends - height) * (air_ends + height + 2 * frame.air.earth)) - along;
    }
};

/// The share of sunlight that arrives at a height. `up` says how high the sun stands there.
float3 sunThrough(float height, float up) {
    static const int step_count = 10;

    Way way = { height, up };
    // The ground does not cut off the light of the whole sun at once.
    float horizon = -sqrt(max(0, 1 - pow(frame.air.earth / way.radius(), 2)));
    float above = smoothstep(horizon - 0.005, horizon + 0.005, up);
    if (above == 0) return 0;

    way.up = max(up, horizon + 0.0005);
    float far = way.toSpace();
    float3 taken = 0;
    for (int i = 0; i < step_count; i++) {
        float part = (i + 0.5) / step_count;
        taken += stuffAt(way.heightAfter(far * part * part)).takes * (far * 2 * part / step_count);
    }
    return exp(-taken) * above;
}

/// Light from all around that was sent aside more than once, for sunlight of 1.
float3 scatteredAt(float height) {
    float place = sqrt(saturate(height / air_ends)) * (air_heights - 1);
    int below = min(int(place), air_heights - 2);
    return lerp(frame.scattered[below].light.rgb, frame.scattered[below + 1].light.rgb, place - below);
}

/// How much of the light goes on in each direction. Gas sends it forward and back alike.
float gasToward(float straight) {
    return 3 / (16 * pi) * (1 + straight * straight);
}

/// Droplets send most of it nearly straight on (Cornette and Shanks 1992).
float hazeToward(float straight) {
    static const float g = 0.8;
    return 3 / (8 * pi) * (1 - g * g) * (1 + straight * straight) / ((2 + g * g) * pow(1 + g * g - 2 * g * straight, 1.5));
}

struct Found {
    /// The light that the air on the way sends to the eye, for sunlight of 1.
    float3 light;
    /// How much of any even light around would be sent there.
    float3 sent;
    /// The share of light that comes through all of it.
    float3 through;
};

/// Goes along a way and collects light. `beside` is how much of the way leads toward the sun over the ground.
Found lightOnWay(Way way, float beside, float sun_up, int step_count, bool is_first) {
    float ground = way.toGround();
    float far = ground > 0 ? ground : way.toSpace();
    float sun_beside = sqrt(1 - sun_up * sun_up);
    float straight = beside * sun_beside + way.up * sun_up;

    Found found = { 0, 0, 1 };
    for (int i = 0; i < step_count; i++) {
        float begin = float(i) / step_count;
        float end = float(i + 1) / step_count;
        float here = far * (begin * begin + end * end) * 0.5;
        float length = far * (end * end - begin * begin);

        float height = max(way.heightAfter(here), 0);
        Stuff stuff = stuffAt(height);
        float3 left = exp(-stuff.takes * length);
        float sun_here = (way.radius() * sun_up + here * straight) / (frame.air.earth + height);

        float3 sunlight = sunThrough(height, sun_here);
        float3 light;
        if (is_first) light = sunlight * stuff.sends() / (4 * pi);
        else light = sunlight * (stuff.gas_sends * gasToward(straight) + stuff.haze_sends * hazeToward(straight)) + scatteredAt(height) * stuff.sends();

        // What is sent within a step also loses some on the rest of it.
        float3 share = found.through * (1 - left) / max(stuff.takes, 1e-12);
        found.light += light * share;
        found.sent += stuff.sends() * share;
        found.through *= left;
    }
    if (ground > 0) {
        float sun_there = (way.radius() * sun_up + ground * straight) / frame.air.earth;
        found.light += found.through * far_ground / pi * saturate(sun_there) * sunThrough(0, sun_there);
    }
    return found;
}

/// Each time light is sent aside, the same share of it is sent aside again, so all times together have a simple sum.
[shader("compute")] [numthreads(air_heights, 1, 1)]
void scatterAgain(uint3 id : SV_DispatchThreadID) {
    static const int direction_count = 64;

    float height = air_ends * pow(id.x / float(air_heights - 1), 2) * 0.999;
    float3 light = 0;
    float3 sent = 0;
    for (int i = 0; i < direction_count; i++) {
        float up = 1 - 2 * (i + 0.5) / direction_count;
        float beside = cos(i * 2.39996323) * sqrt(1 - up * up);
        Found found = lightOnWay({ height, up }, beside, frame.day, 16, true);
        light += found.light / direction_count;
        sent += found.sent / direction_count;
    }
    frame.scattered[id.x].light = float4(light / (1 - sent), 0);
}

[shader("compute")] [numthreads(8, 8, 1)]
void measureSky(uint3 id : SV_DispatchThreadID) {
    if (id.x >= sky_around || id.y >= sky_up) return;

    // The other way round from `placeInSky`.
    float2 place = float2(id.xy) / float2(sky_around - 1, sky_up - 1);
    float toward_sun = 1 - 2 * place.x * place.x;
    float up = 1 - pow(1 - place.y * place.y, 2);

    Way way = { max(frame.eye.y, 1), up };
    Found found = lightOnWay(way, toward_sun * sqrt(1 - up * up), frame.day, 32, false);
    images[sky_written][id.xy] = float4(found.light * frame.air.sun * pi, 1);
}
