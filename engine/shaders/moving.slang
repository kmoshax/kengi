// How things moved since the last picture. The way of the eye is known from how far away they are, so a thing only tells what it did itself.
__exported import frame;
import picture;

/// Where a place of the world was in the last picture, from 0 to 1 across it and down.
float2 shownBefore(float3 place) {
    float4 shown = mul(frame.before.view, float4(place, 1));
    return (shown.xy / max(shown.w, 0.01) - frame.before.offset) * 0.5 + 0.5;
}

/// For `Seen.moved`: what is at `now` was at `before` in the last picture. It is 0 for whatever stands still.
float2 movedFrom(float3 before, float3 now) {
    return shownBefore(before) - shownBefore(now);
}

/// For `Seen.moved` of what always changes in a way that nobody can tell. Little is remembered of it.
static const float2 changing = float2(1e-6, 0);

/// For something clear that was at `before`. What is known about its pixel is how far away the solid thing behind it is.
float2 movedInFront(float3 before, float2 pixel) {
    return movedFrom(before, frame.eye + wayThrough(pixel / float2(frame.drawn)) * distanceAt(int2(pixel)));
}
