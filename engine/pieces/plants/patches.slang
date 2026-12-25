// A meadow is a patchwork. In each patch some herbs have pushed the others out, and grow higher or lower and thicker or thinner than next to
// it. That is worked out for every square metre around the eye, and each blade looks up where it stands.
import meadow;
import noise;
__exported import plants.squares;

/// The first patch around the eye.
static int2 first_patch = plants.corner * patches_in_square;

Patch patchFor(int2 at) {
    float2 place = at + 0.5;
    Growing growing = growingAt(place, uneven(uint3(at, 91)).x);
    Sward sward = plants.swards[growing.sward];

    float all = 0;
    float before = 0;
    float sums[herbs_each];
    for (uint i = 0; i < herbs_each; i++) {
        if (i < sward.count) {
            Herb herb = plants.herbs[sward.first + i];
            // How much better than elsewhere it grows here. A patch is 2 to 15 metres wide.
            float well = softNoise(place / 14 + i * 13.7, 0.02) * 0.6 + softNoise(place / 4 + i * 7.3, 0.05) * 0.4 - 0.5;
            all += (herb.until - before) * exp(herb.patchy * 16 * well);
            before = herb.until;
        }
        sums[i] = all;
    }

    Patch patch;
    patch.chances = 0;
    for (uint i = 0; i < herbs_each; i++) patch.chances[i / 4] |= uint(round(sums[i] / all * 255)) << i % 4 * 8;

    float thick = growing.thick * lerp(0.7, 1, softNoise(place / 5 + 71, 0.05));
    // Short where the grass is thin, and high where the soil is good.
    float high = lerp(0.45, 0.9, softNoise(place / 17 + 31, 0.02)) * lerp(0.7, 1.1, softNoise(place / 3.1 + 3, 0.05)) * lerp(0.4, 1, growing.thick);
    float pressed = smoothstep(0.60, 0.78, softNoise(place / 7 + 57, 0.03));
    patch.growth = growing.sward | uint(round(thick * 255)) << 8 | uint(round(high * 255)) << 16 | uint(round(pressed * 255)) << 24;

    uint3 tint = uint3(round(saturate(meadowColor(1, place, 0.3) / most_tint) * 255));
    patch.tint = tint.r | tint.g << 8 | tint.b << 16;
    return patch;
}

/// Neighbouring patches reach half a metre into each other: `own` is two numbers of a blade from 0 to 1.
Patch patchAt(float2 place, float2 own) {
    int2 at = clamp(int2(floor(place + own - 0.5)) - first_patch, 0, near_patches - 1);
    return plants.patches[at.y * near_patches + at.x];
}

/// `chance` from 0 to 1 picks one of the herbs. Gives its number.
uint herbIn(Patch patch, float chance) {
    uint which = 0;
    while (which < herbs_each - 1 && chance * 255 > (patch.chances[which / 4] >> which % 4 * 8 & 255)) which++;
    return plants.swards[patch.growth & 255].first + which;
}

/// How thick it is, how high it grows and how far it is pressed down.
float3 growthOf(Patch patch) {
    return float3(patch.growth >> uint3(8, 16, 24) & 255) / 255;
}

float3 tintOf(Patch patch) {
    return float3(patch.tint >> uint3(0, 8, 16) & 255) / 255 * most_tint;
}
