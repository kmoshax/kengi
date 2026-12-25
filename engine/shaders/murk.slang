// What light meets in water, and in anything else that is less clear than air.
import sky;
__exported import frame;

/// What happens to a colour behind murk: some of it is lost, and light that the murk itself sends on is added.
struct Murky {
    float3 left;
    float3 added;
};

/// Light that comes straight down is lost more slowly than what the eye sees through it, because most of it only changes its way.
static const float loss_downward = 0.6;

/// Seen from `depth` metres below the surface along a way that rises by `rise` on each metre. What is at its end gets less light than
/// it would without murk. `light` is what falls on the surface.
Murky throughMurk(Murk murk, float3 light, float depth, float rise, float far) {
    float3 lost = murk.thickness;
    // It is brighter further up, so both together fall off along the way.
    float3 falls = lost * max(1 - loss_downward * rise, 0.2);
    float end_depth = max(depth - rise * far, 0);
    float3 at_start = exp(-lost * loss_downward * max(depth, 0));
    return { exp(-lost * (far + loss_downward * end_depth)), murk.color * light * at_start * lost / falls * (1 - exp(-falls * far)) };
}

/// All light that falls on something flat under the open sky.
float3 openLight() {
    return sky(float3(0, 0.6, 0.8)) + frame.sun_light * saturate(frame.sun_direction.y);
}

/// Whether the eye looks into murk at once in this direction.
bool isInMurk(float3 direction) {
    Murk murk = frame.murk;
    return dot(murk.away, direction) / dot(frame.forward, direction) + murk.above < 0;
}

float3 murky(float3 color, float3 direction, float far) {
    Murky seen = throughMurk(frame.murk, openLight(), -frame.murk.above, direction.y, far);
    return color * seen.left + seen.added;
}
