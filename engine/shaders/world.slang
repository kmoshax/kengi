// Everything that stands still in the world, as rays see it.
__exported import hit;
import map_rays;
// Asks each piece in turn. It is made from the list of pieces in build.zig.
import pieces;

/// The nearest thing along a ray, if it is nearer than what was hit before.
void traceWorld(float3 from, float3 direction, inout Hit hit) {
    if (frame.nodes != nullptr) traceMap(from, direction, hit);
    tracePieces(from, direction, hit);
}

/// Whether light goes so far without being stopped.
bool isFree(float3 from, float3 direction, float reach) {
    Hit hit = nothingWithin(reach);
    traceWorld(from, direction, hit);
    return hit.far >= reach;
}
