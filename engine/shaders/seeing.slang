// Who is seen by the view that is drawn now, and how finely. `view` is 0 for the picture, and from 1 on it counts the shadow maps.
// View in drawing/view.zig says the same on the CPU.
__exported import frame;

static bool is_shadow = view > 0;

/// Where a place of the world is in the shadow map that is drawn now.
float4 inShadowMap(float3 place) {
    return mul(frame.suns[view - 1], float4(place, 1));
}

/// Whether anything of a ball is in the picture, or its shadow in the shadow map, however far away the ball is.
bool isSeen(float3 middle, float radius) {
    if (is_shadow) return all(abs(inShadowMap(middle).xy) < 1 + radius * length(frame.suns[view - 1][0].xyz));

    float3 way = middle - frame.eye;
    float ahead = dot(way, frame.forward);
    float aside = abs(dot(way, frame.right));
    float above = abs(dot(way, frame.up));
    return ahead > -radius && aside <= ahead * frame.tan_x + radius * sqrt(1 + frame.tan_x * frame.tan_x)
        && above <= ahead * frame.tan_y + radius * sqrt(1 + frame.tan_y * frame.tan_y);
}

/// Metres that a pixel shows so far away. A texel of a shadow map shows the same everywhere.
float pixelAt(float far) {
    if (is_shadow) return 2 * frame.shadow_texel / length(frame.suns[view - 1][0].xyz);
    return far * frame.tan_y * 2 / frame.drawn.y;
}
