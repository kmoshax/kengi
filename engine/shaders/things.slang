// Decides for one view which things are drawn, and writes those of each group behind one another. What is hidden in the picture is found in
// two steps: first everything is drawn that the picture before did not hide, and then what the new one shows after all (Ulrich Haar and
// Sebastian Aaltonen, "GPU-Driven Rendering Pipelines", 2015).
import farthest;
import seeing;

/// The place among the choices for what is drawn in the second step.
static const uint late = views;

bool isDrawn(Thing one) {
    float pixel = pixelAt(max(length(one.middle - frame.eye) - one.radius, 0));
    return pixel >= one.finest && pixel < one.coarsest && isSeen(one.middle, one.radius);
}

bool wasHidden(Thing one) {
    return frame.before.is_known != 0 && isHidden(one.middle, one.radius, frame.before.view, farthest_before);
}

Draw drawOf(Thing one, uint count) {
    return { one.count, count, one.first, 0, one.number };
}

void add(Thing one, uint choice) {
    uint place;
    InterlockedAdd(frame.group_counts[choice * most_groups + one.group], 1, place);
    frame.draws[choice * frame.thing_count + frame.groups[one.group].first + place] = drawOf(one, 1);
}

[shader("compute")] [numthreads(64, 1, 1)]
void choose(uint3 id : SV_DispatchThreadID) {
    if (id.x >= frame.thing_count) return;

    Thing one = frame.things[id.x];
    bool waits = frame.groups[one.group].is_clear != 0;
    if (waits || !isDrawn(one)) return;
    if (!is_shadow && wasHidden(one)) return;
    add(one, view);
}

/// What is clear comes last and has to keep its order, so there a thing that is not seen stays, with nothing to draw.
[shader("compute")] [numthreads(64, 1, 1)]
void chooseLate(uint3 id : SV_DispatchThreadID) {
    if (id.x >= frame.thing_count) return;

    Thing one = frame.things[id.x];
    bool is_clear = frame.groups[one.group].is_clear != 0;
    bool is_new = isDrawn(one) && (is_clear || wasHidden(one)) && !isHidden(one.middle, one.radius, frame.view, farthest_now);
    if (is_clear) frame.draws[late * frame.thing_count + id.x] = drawOf(one, is_new ? 1 : 0);
    else if (is_new) add(one, late);
}

/// The finest level, from the pixels that lie in each part or touch it.
[shader("compute")] [numthreads(8, 8, 1)]
void findFarthest(uint3 id : SV_DispatchThreadID) {
    int2 part = int2(id.xy);
    int2 drawn = int2(frame.drawn);
    int2 from = part * drawn / partsIn(0);
    int2 to = max(((part + 1) * drawn - 1) / partsIn(0), from);

    float farthest = 1;
    for (int y = from.y; y <= to.y; y++) {
        for (int x = from.x; x <= to.x; x++) farthest = min(farthest, textures[depth].Load(int3(x, y, 0)).r);
    }
    frame.farthest[farthest_now + placeOf(part, 0)] = farthest;
}

/// The level `thing`, from the one before it.
[shader("compute")] [numthreads(8, 8, 1)]
void joinFarthest(uint3 id : SV_DispatchThreadID) {
    int level = int(thing);
    int2 part = int2(id.xy);
    if (any(part >= partsIn(level))) return;

    float farthest = 1;
    for (int i = 0; i < 4; i++) farthest = min(farthest, frame.farthest[farthest_now + placeOf(part * 2 + int2(i & 1, i >> 1), level - 1)]);
    frame.farthest[farthest_now + placeOf(part, level)] = farthest;
}
