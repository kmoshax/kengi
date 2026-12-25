// Works out one square of each group of waves, in every size that it may be looked at in. Waves too small for a pixel are left out
// of it, and only counted, so that nothing flickers and water far away still looks rough.
__exported import frame;
__exported import water.layout;
import water.pixel;

/// One pixel of one level.
struct SquarePixel {
    uint2 at;
    /// How many pixels there are along each side of its level.
    uint side;
};

/// Levels lie one after the other, the largest first.
SquarePixel pixelOf(uint number) {
    uint side = square_side;
    while (number >= side * side) {
        number -= side * side;
        side /= 2;
    }
    return { uint2(number % side, number / side), side };
}

/// How much of a wave is left when it is averaged over a pixel. `half_turn` is how far it turns from the middle to the edge.
float leftOf(float half_turn) {
    if (abs(half_turn) < 1e-3) return 1;
    if (abs(half_turn) > 3.14159) return 0;
    float once = sin(half_turn) / half_turn;
    return once * once;
}

/// Foam stays where a wave broke for a while. Of waves that are too small for the pixel, a part is always breaking.
float foamAfter(float before, float squeeze, float lost, float seconds) {
    static const float breaks = 0.21;
    static const float all_breaks = 0.36;
    static const float fades = 0.35;
    float strays = 1.4 * sharpness_percent / 100.0 * sqrt(lost);
    float now = smoothstep(breaks - strays, all_breaks + strays, squeeze);
    return max(isfinite(before) ? before * exp(-seconds * fades) : 0, now);
}

void workOut(Sea sea, uint group, uint number) {
    if (number >= square_pixels) return;
    Square square = sea.squares[group];
    SquarePixel pixel = pixelOf(number);
    float size = square.side / pixel.side;
    float2 other = float2(-square.axis.y, square.axis.x);
    float2 inside = (pixel.at + 0.5) * size;
    float2 place = square.axis * inside.x + other * inside.y;

    static const float sharp = sharpness_percent / 100.0;
    float3 move = 0;
    float2 slope = 0;
    float squeeze = 0;
    float lost = 0;
    for (uint i = 0; i < waves_in_group; i++) {
        Wave wave = sea.waves[group * waves_in_group + i];
        float left = leftOf(dot(wave.way, square.axis) * size * 0.5) * leftOf(dot(wave.way, other) * size * 0.5);
        float length = length(wave.way);
        float steep = wave.height * length;
        lost += 0.5 * steep * steep * (1 - left * left);
        if (left == 0) continue;

        float sine, cosine;
        sincos(dot(wave.way, place) + wave.turn, sine, cosine);
        move += left * wave.height * float3(-sharp * sine * wave.way.x / length, cosine, -sharp * sine * wave.way.y / length);
        slope -= left * wave.height * sine * wave.way;
        squeeze += left * sharp * steep * cosine;
    }

    // Pictures are averaged when they are looked at, and squares may be averaged, but not a variance (Dupuy and Bruneton, "Real-time
    // Animation and Rendering of Ocean Whitecaps", 2012).
    square.slopes[number] = packed(float4(slope, squeeze, lost + dot(slope, slope)));
    if (group < lifting_groups) {
        float before = f16tof32(square.moves[number].high >> 16);
        square.moves[number] = packed(float4(move, foamAfter(before, squeeze, lost, sea.waited)));
    }
}
