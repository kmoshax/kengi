// Everything that stands still in the world, as rays see it.
__exported import hit;
import map_rays;
// Asks each piece in turn. It is made from the list of pieces in build.zig.
import pieces;

/// The nearest thing along a ray, if it is nearer than what was hit before.
void traceWorld(Ray ray, inout Hit hit) {
    if (frame.nodes != nullptr && !ray.only_changing) traceMap(ray, hit);
    tracePieces(ray, hit);
}

/// Whether a ray goes so far without being stopped.
bool isFree(Ray ray, float reach) {
    ray.any = true;
    Hit hit = nothingWithin(reach);
    traceWorld(ray, hit);
    return hit.far >= reach;
}
