// What is seen while a mouth is open: wet, and in the shade of the lips.
import noise;
__exported import people.flesh;

/// Light only gets in as far as the mouth is open.
void behindLips(inout Flesh flesh) {
    flesh.open.w *= lerp(0.08, 1, smoothstep(0, 0.6, cast.mouth));
}

float4 gumsSeen(FleshPoint input) {
    Flesh flesh = fleshAt(input);
    behindLips(flesh);
    float pixel = length(fwidth(input.uv));
    float uneven = softNoise(input.uv * 70, pixel * 70);
    flesh.fine_normal = bumped(input.world, flesh.smooth_normal, uneven * 3e-4);

    float3 color = float3(0.42, 0.14, 0.13) * (0.8 + 0.4 * uneven);
    return seenFlesh(flesh, insideLight(flesh, color) + outsideShine(flesh, 0.32, 0.5));
}

float4 teethSeen(FleshPoint input) {
    Flesh flesh = fleshAt(input);
    behindLips(flesh);
    float pixel = length(fwidth(input.uv));
    float3 color = float3(0.62, 0.55, 0.43) * (0.92 + 0.16 * softNoise(input.uv * 25, pixel * 25));
    return seenFlesh(flesh, insideLight(flesh, color) + outsideShine(flesh, 0.24, 0.4));
}
