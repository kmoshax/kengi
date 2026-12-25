// What a ray finds.
__exported import frame;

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
