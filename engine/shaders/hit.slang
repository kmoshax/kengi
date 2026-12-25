// A ray, and what it finds.
__exported import frame;

struct Ray {
    float3 from;
    float3 direction;
    /// Whatever stops it will do, so it need not be the nearest.
    bool any = false;
    /// Leaves out what never changes, for whoever remembers it.
    bool only_changing = false;
    /// Finds only what has the same sides for rays as in the picture, such as walls, and not hills and trees, which rays know roughly.
    bool only_exact = false;
};

/// Whoever finds something nearer writes all of it.
struct Hit {
    /// As far as the ray may go, until something nearer is found.
    float far;
    float3 normal;
    /// How much of each colour of light the surface sends on.
    float3 color;
    /// The back of a triangle, so the ray began inside a wall.
    bool is_back;
};

Hit nothingWithin(float far) {
    return { far, float3(0), float3(0), false };
}
