// Smooth ways between the pixels of a picture. Neighbours that are read at once, between two pixels, cost no more than one.

/// How much each of the four pixels around a place counts in a cubic B-spline. `inside` is how far it is from the second to the third.
float4 splineWeights(float inside) {
    float4 weights;
    weights.x = (1 - inside) * (1 - inside) * (1 - inside);
    weights.y = 4 - 6 * inside * inside + 3 * inside * inside * inside;
    weights.w = inside * inside * inside;
    weights.z = 6 - weights.x - weights.y - weights.w;
    return weights / 6;
}

/// Two reads for the four pixels: where they are, counted from the middle of the first pixel of the picture, and how much each counts.
struct TwoReads {
    float2 at;
    float2 weight;
};

TwoReads readsAt(float position) {
    float low = floor(position);
    float4 weights = splineWeights(position - low);

    TwoReads reads;
    reads.weight = float2(weights.x + weights.y, weights.z + weights.w);
    reads.at = low + float2(-1, 1) + weights.yw / reads.weight;
    return reads;
}

/// Softer: three reads for the same four pixels spread over their neighbours, which makes six.
struct ThreeReads {
    float3 at;
    float3 weight;
};

ThreeReads softReadsAt(float position) {
    float low = floor(position);
    float4 weights = splineWeights(position - low);
    float3 first = float3(weights.x, 1 - weights.w, weights.z + weights.w);
    float3 second = float3(weights.x + weights.y, 1 - weights.x, weights.w);

    ThreeReads reads;
    reads.weight = (first + second) / 3;
    reads.at = low + float3(-2, 0, 2) + second / (first + second);
    return reads;
}
