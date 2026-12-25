// The sky, wherever nothing else is drawn.
import light;

struct SkyPoint {
    float4 place : SV_Position;
    float2 at : AT;
};

/// One triangle that covers the whole screen.
[shader("vertex")]
SkyPoint skyVertex(uint vertex : SV_VertexID) {
    SkyPoint output;
    output.at = float2(vertex == 1 ? 3 : -1, vertex == 2 ? 3 : -1);
    output.place = float4(output.at, 0, 1);
    return output;
}

[shader("fragment")]
float4 skyPixel(SkyPoint input) : SV_Target {
    float3 direction = normalize(frame.forward + frame.right * input.at.x * frame.tan_x - frame.up * input.at.y * frame.tan_y);
    // From inside murk the sky is a bright patch above, and dark everywhere else.
    if (frame.murk.thickness > 0) return float4(hazy(heaven(direction), direction, 14 - 11 * smoothstep(0.35, 0.75, direction.y)), 1);
    return float4(heaven(direction), 1);
}
