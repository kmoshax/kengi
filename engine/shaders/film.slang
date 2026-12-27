// What a film makes of light.
import frame;

float brightness(float3 color) {
    return dot(color, float3(0.2126, 0.7152, 0.0722));
}

/// Bright areas roll off softly and lose colour, like on film, and no colour turns into another one on the way (AgX, by Troy Sobotka).
float3 film(float3 color) {
    // Each layer of a film also sees a little of what is meant for the others, which makes leaves warmer and leaves grey alone.
    static const float3x3 layers = float3x3(
        0.88, 0.18, -0.06,
        0.03, 0.95, 0.02,
        0.01, 0.03, 0.96);
    static const float3x3 toward_grey = float3x3(
        0.842479, 0.078434, 0.079224,
        0.042328, 0.878469, 0.079166,
        0.042376, 0.078434, 0.879143);
    static const float3x3 away_from_grey = float3x3(
        1.196879, -0.098021, -0.099030,
        -0.052897, 1.151903, -0.098961,
        -0.052972, -0.098043, 1.151074);
    // The darkest and the brightest light that can be told apart, in steps of twice as much.
    static const float darkest = -12.47393;
    static const float brightest = 4.026069;
    /// What is brighter than this gets brighter, and what is darker gets darker.
    static const float middle = 0.45;
    static const float contrast = 1.45;

    float3 seen = max(mul(toward_grey, max(mul(layers, color), 0)), 1e-10);
    float3 step = saturate((log2(seen) - darkest) / (brightest - darkest));
    float3 square = step * step;
    float3 fourth = square * square;
    float3 shown = 15.5 * fourth * square - 40.14 * fourth * step + 31.96 * fourth
        - 6.868 * square * step + 0.4298 * square + 0.1191 * step - 0.00232;

    shown = middle * pow(max(shown, 0) / middle, contrast);
    shown = lerp(brightness(shown), shown, frame.colourfulness);
    return saturate(pow(max(mul(away_from_grey, shown), 0), 2.2));
}
