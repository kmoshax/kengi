// Blades and leaves are strips that end in a point.

/// One corner of a strip: how far along it is, from 0 to 1, and on which side.
struct OnStrip {
    float along;
    float side;
};

OnStrip onStrip(uint corner, uint pieces) {
    if (corner == pieces * 2) return { 1, 0 };
    return { float(corner / 2) / pieces, corner % 2 == 0 ? -1.0 : 1.0 };
}
