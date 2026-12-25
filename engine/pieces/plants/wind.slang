// The wind. Gusts run over the land, and everything that grows bends with them.
__exported import frame;
import noise;

/// Where it blows to.
static const float2 wind_way = float2(0.82, 0.57);

/// How hard it blows at a place, from 0 to 1.
float gustAt(float2 place, float time) {
    static const float speed = 5.5;
    float2 along = place - wind_way * time * speed;
    // Across the wind a gust is wider than along it.
    float2 turned = float2(dot(along, wind_way), dot(along, float2(-wind_way.y, wind_way.x)) * 0.45);
    float large = softNoise(turned / 30, 0.02);
    float small = softNoise(turned / 7 + 17, 0.05);
    return saturate((large - 0.35) * 1.5) * (0.6 + 0.4 * small) + small * 0.12;
}

/// Everything trembles in its own time. `own` is a different number for each thing.
float trembling(float own, float speed, float time) {
    time *= speed * (0.8 + 0.4 * frac(own * 7.3));
    time += own * 40;
    return sin(time) * 0.6 + sin(time * 2.3 + own * 11) * 0.4;
}
