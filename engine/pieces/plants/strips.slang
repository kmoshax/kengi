// Blades and leaves are strips that end in a point, and leaves far away are diamonds.

/// One corner of a strip: how far along it is, from 0 to 1, and on which side.
struct OnStrip {
    float along;
    float side;
};

OnStrip onStrip(uint corner, uint pieces) {
    if (corner == pieces * 2) return { 1, 0 };
    return { float(corner / 2) / pieces, corner % 2 == 0 ? -1.0 : 1.0 };
}

static const uint diamond_corners = 4;

OnStrip onDiamond(uint corner) {
    if (corner == 0) return { 0, 0 };
    if (corner == 3) return { 1, 0 };
    return { 0.5, corner == 1 ? -1.0 : 1.0 };
}
