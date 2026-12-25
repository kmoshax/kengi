// What a ray finds.
__exported import frame;

struct Hit {
    float far;
    float3 normal;
    /// What was hit: 0 for nothing, one of the marks below, or the colour of a box.
    uint color;
};

/// The back of a triangle, so the ray began inside a wall.
static const uint back_side = 0xffffffffu;
/// The lower bits are the material of a triangle, or the kind of a block.
static const uint map_mark = 0x80000000u;
static const uint block_mark = 0x40000000u;

Hit nothingWithin(float far) {
    return { far, float3(0), 0 };
}

/// The colour for `Hit.color`, or for a box to draw.
float3 paint(uint color) {
    if (color == back_side) return 0;
    if ((color & (map_mark | block_mark)) == block_mark) return frame.kinds[color & 255].color * 0.85;
    if ((color & map_mark) != 0) return frame.materials[color & 0xffffff].tint * 0.85;
    return pow(float3(color & 255, color >> 8 & 255, color >> 16 & 255) / 255, 2.2);
}
