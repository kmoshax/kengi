// What a ray meets in the world. `traceWorld` is made while building, from the list of pieces.
__exported import pieces;

/// Whether a ray goes so far without being stopped.
bool isFree(Ray ray, float reach) {
    ray.any = true;
    Hit hit = nothingWithin(reach);
    traceWorld(ray, hit);
    return hit.far >= reach;
}
