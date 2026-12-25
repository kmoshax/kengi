// Everything that stands still in the world, as rays see it.
__exported import rays;
import map_rays;
import block_rays;

/// The nearest thing along a ray, if it is nearer than what was hit before.
void traceWorld(float3 from, float3 direction, inout Hit hit) {
    if (frame.nodes != nullptr) traceMap(from, direction, hit);
    if (frame.cells != nullptr) traceLand(from, direction, hit);
}

/// Whether light goes so far without being stopped.
bool isFree(float3 from, float3 direction, float reach) {
    Hit hit = nothingWithin(reach);
    traceWorld(from, direction, hit);
    return hit.far >= reach;
}
