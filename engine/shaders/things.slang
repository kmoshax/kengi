// Decides for one view which things are drawn. A thing that is not seen keeps its place among the draws, with nothing to draw. On an
// RTX 4050 the first 16 000 such places cost 0.05 ms for all views together, and 64 000 cost 0.6 ms. From about there on it pays to
// move those that are seen together.
import seeing;

bool isDrawn(Thing one) {
    float pixel = pixelAt(max(length(one.middle - frame.eye) - one.radius, 0));
    return pixel >= one.finest && pixel < one.coarsest && isSeen(one.middle, one.radius);
}

[shader("compute")] [numthreads(64, 1, 1)]
void choose(uint3 id : SV_DispatchThreadID) {
    uint which = id.x;
    if (which >= frame.thing_count) return;

    Thing one = frame.things[which];
    Draw draw = { one.count, isDrawn(one) ? 1 : 0, one.first, 0, one.number };
    frame.draws[view * frame.thing_count + which] = draw;
}
