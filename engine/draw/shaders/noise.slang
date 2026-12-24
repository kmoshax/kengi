// Uneven numbers that are the same every time.

float hash(float3 p) {
    p = frac(p * 0.3183099 + 0.1);
    p *= 17;
    return frac(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float noise(float3 x) {
    float3 i = floor(x), f = frac(x);
    f = f * f * (3 - 2 * f);
    return lerp(lerp(lerp(hash(i), hash(i + float3(1,0,0)), f.x), lerp(hash(i + float3(0,1,0)), hash(i + float3(1,1,0)), f.x), f.y),
                lerp(lerp(hash(i + float3(0,0,1)), hash(i + float3(1,0,1)), f.x), lerp(hash(i + float3(0,1,1)), hash(i + float3(1,1,1)), f.x), f.y), f.z);
}
