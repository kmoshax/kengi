//! What games ask thousands of times for every picture. It is a program part of its own, so that it is as quick as it can be also in
//! a game that is compiled in a second while somebody changes it.
const math = @import("math");

export fn kengi_noise(x: f32, y: f32, z: f32, octaves: u32) f32 {
    const point: math.V3 = .{ x, y, z };
    return if (octaves == 1) math.noise(point) else math.roughNoise(point, octaves);
}
