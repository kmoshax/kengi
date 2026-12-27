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

/// Four pixels in each direction, with more weight on those in the middle, which keeps edges sharp (Edwin Catmull and Raphael Rom, 1974).
/// The corners matter little, so five reads are enough (Jorge Jimenez, "Filmic SMAA", 2016).
struct SharpReads {
    /// Where in the picture, from 0 to 1, and how much it counts. Together that is a little less than 1.
    float3 at[5];

    __init(float2 uv, float2 size) {
        float2 place = uv * size;
        float2 middle = floor(place - 0.5) + 0.5;
        float2 inside = place - middle;
        float2 first = inside * (-0.5 + inside * (1 - 0.5 * inside));
        float2 second = 1 + inside * inside * (-2.5 + 1.5 * inside);
        float2 third = inside * (0.5 + inside * (2 - 1.5 * inside));
        float2 last = inside * inside * (-0.5 + 0.5 * inside);
        float2 both = second + third;

        float2 low = (middle - 1) / size;
        float2 center = (middle + third / both) / size;
        float2 high = (middle + 2) / size;
        at[0] = float3(center.x, center.y, both.x * both.y);
        at[1] = float3(center.x, low.y, both.x * first.y);
        at[2] = float3(low.x, center.y, first.x * both.y);
        at[3] = float3(high.x, center.y, last.x * both.y);
        at[4] = float3(center.x, high.y, both.x * last.y);
    }
};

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
