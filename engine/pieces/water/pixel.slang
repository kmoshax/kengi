__exported import water.layout;

Pixel packed(float4 value) {
    uint4 halves = f32tof16(value);
    return { halves.x | halves.y << 16, halves.z | halves.w << 16 };
}
